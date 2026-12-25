import Foundation

/// The JavaScript that captures audio inside the keyboard's hidden WKWebView.
///
/// Kept platform-neutral (plain strings) so the resampler in `worklet` can be unit-tested
/// on the Mac in JavaScriptCore, while `WebMicRecorder` (iOS only) loads `page`.
///
/// Every message the page posts carries the session generation that native code passed to
/// `startMic`/`stopMic`. Native code drops messages from any other generation, so a superseded
/// session can never write into a newer recording.
enum WebMicScripts {
    /// AudioWorkletProcessor: converts the input to 16 kHz mono and posts Int16 chunks of
    /// 1600 samples (100 ms).
    ///
    /// Resampling uses a fractional output clock, so it is correct for any input rate, including
    /// rates below 16 kHz (which upsample) and rates such as 44.1 kHz. Above 16 kHz the input is
    /// low-passed first (RBJ biquad, 7 kHz, Q 0.707) so content above 8 kHz cannot fold back into
    /// the speech band. At 16 kHz the path is an exact pass-through.
    ///
    /// Runs on the audio render thread, which WebKit does not throttle the way it throttles a
    /// hidden page's main thread.
    static let worklet = #"""
    class PCM16 extends AudioWorkletProcessor {
      constructor(){
        super();
        this.step = 16000 / sampleRate;            // output samples per input sample
        this.frac = 0; this.acc = 0; this.cnt = 0; this.last = 0;
        this.buf = new Int16Array(1600); this.n = 0;
        this.lp = sampleRate > 16000 ? PCM16.lowpass(sampleRate, 7000, 0.7071) : null;
        this.x1 = 0; this.x2 = 0; this.y1 = 0; this.y2 = 0;
        this.port.onmessage = (e) => { if (e.data === 'flush') { this.flush(); this.port.postMessage({flushed:true}); } };
      }
      static lowpass(fs, fc, q){
        const w = 2 * Math.PI * fc / fs, c = Math.cos(w), al = Math.sin(w) / (2 * q), a0 = 1 + al;
        return { b0: (1 - c) / 2 / a0, b1: (1 - c) / a0, b2: (1 - c) / 2 / a0, a1: -2 * c / a0, a2: (1 - al) / a0 };
      }
      emit(v){
        v = Math.max(-1, Math.min(1, v));
        this.buf[this.n++] = v < 0 ? v * 0x8000 : v * 0x7FFF;
        if (this.n === this.buf.length) { this.port.postMessage({pcm: this.buf.slice(0)}); this.n = 0; }
      }
      flush(){
        // The unfinished averaging bucket is emitted as a final short sample, then the buffer.
        if (this.cnt > 0) { this.emit(this.acc / this.cnt); this.acc = 0; this.cnt = 0; }
        if (this.n > 0) { this.port.postMessage({pcm: this.buf.slice(0, this.n)}); this.n = 0; }
      }
      process(inputs){
        const ch = inputs[0] && inputs[0][0];
        if (ch) {
          const lp = this.lp;
          for (let i = 0; i < ch.length; i++) {
            let x = ch[i];
            if (lp) {
              const y = lp.b0 * x + lp.b1 * this.x1 + lp.b2 * this.x2 - lp.a1 * this.y1 - lp.a2 * this.y2;
              this.x2 = this.x1; this.x1 = x; this.y2 = this.y1; this.y1 = y; x = y;
            }
            this.acc += x; this.cnt++;
            this.frac += this.step;
            while (this.frac >= 1) {
              const v = this.cnt > 0 ? this.acc / this.cnt : this.last;
              this.last = v; this.acc = 0; this.cnt = 0; this.frac -= 1;
              this.emit(v);
            }
          }
        }
        return true;
      }
    }
    registerProcessor('pcm16', PCM16);
"""#

    /// The page: getUserMedia -> AudioWorkletNode -> base64 chunks to native.
    static var page: String {
        pageTemplate.replacingOccurrences(of: "__WORKLET__", with: jsStringLiteral(worklet))
            .replacingOccurrences(of: "__TEST_TONE__", with: testTone)
    }

    /// Simulator tests record a synthetic tone instead of the microphone. Not in release builds.
    #if DEBUG
    private static let testTone = """
        if (synthHz !== null) {
          s.sctx = new (window.AudioContext||window.webkitAudioContext)();
          const osc = s.sctx.createOscillator(); osc.frequency.value = synthHz;
          const g = s.sctx.createGain(); g.gain.value = 0.5;
          const dest = s.sctx.createMediaStreamDestination(); osc.connect(g); g.connect(dest); osc.start();
          s.stream = dest.stream;
        } else
        """
    #else
    private static let testTone = ""
    #endif

    private static let pageTemplate = #"""
<!doctype html><html><body><script>
    // Capture runs in an AudioWorklet (audio render thread). The old ScriptProcessor ran on
    // the page's main thread, which WebKit throttles for a hidden view, dropping audio.
    const WORKLET = __WORKLET__;

    // `live` is the session whose graph is running. `curGen` is the only generation a pending
    // startMic may still complete for. Both are only ever replaced synchronously, so a stop or a
    // newer start can never tear down the graph of a different session.
    let live = null, curGen = null;

    function post(o){ window.webkit.messageHandlers.mic.postMessage(o); }
    function toB64(int16){ const u8=new Uint8Array(int16.buffer, int16.byteOffset, int16.byteLength); let s=''; for(let i=0;i<u8.length;i+=0x8000){ s+=String.fromCharCode.apply(null,u8.subarray(i,i+0x8000)); } return btoa(s); }
    function ev(gen, name){ post({kind:'event', gen: gen, name: name, at: Date.now()}); }

    // Tears down one session's objects. Takes the session object, never the globals.
    function teardown(s){
      if (!s) return;
      try { if (s.node) { s.node.port.onmessage = null; s.node.disconnect(); } } catch(e) {}
      try { if (s.src) s.src.disconnect(); } catch(e) {}
      // Clear handlers before closing: a deliberate close is not an interruption.
      try { if (s.ctx) s.ctx.onstatechange = null; } catch(e) {}
      try { if (s.stream) s.stream.getTracks().forEach(t => { t.onmute = null; t.onunmute = null; t.onended = null; t.stop(); }); } catch(e) {}
      try { if (s.ctx && s.ctx.state !== 'closed') s.ctx.close(); } catch(e) {}
      try { if (s.sctx && s.sctx.state !== 'closed') s.sctx.close(); } catch(e) {}
    }

    document.addEventListener('visibilitychange', () => { if (live) ev(live.gen, 'visibility:' + document.visibilityState); });

    // Backup poll: WebKit may not fire mute or suspend events for an extension-hosted view.
    setInterval(() => {
      if (!live) return;
      try {
        if (live.stream && live.stream.getAudioTracks().some(t => t.muted)) ev(live.gen, 'muted');
        if (live.ctx && live.ctx.state !== 'running') ev(live.gen, 'ctx:' + live.ctx.state);
      } catch(e) {}
    }, 1000);

    async function startMic(gen, synthHz){
      if (live) { const old = live; live = null; teardown(old); }
      curGen = gen;
      const s = { gen: gen, stream: null, ctx: null, src: null, node: null, sctx: null };
      const stale = () => curGen !== gen;
      try {
        __TEST_TONE__ {
          s.stream = await navigator.mediaDevices.getUserMedia({audio:{echoCancellation:false, noiseSuppression:false, autoGainControl:true, channelCount:1}});
        }
        if (stale()) { teardown(s); return; }

        s.ctx = new (window.AudioContext||window.webkitAudioContext)();
        const url = URL.createObjectURL(new Blob([WORKLET], {type:'application/javascript'}));
        try { await s.ctx.audioWorklet.addModule(url); } finally { URL.revokeObjectURL(url); }
        if (stale()) { teardown(s); return; }

        try { await s.ctx.resume(); } catch(e) {}
        if (s.ctx.state !== 'running') throw new Error('audio context is ' + s.ctx.state);

        s.stream.getAudioTracks().forEach(t => {
          t.onmute = () => ev(gen, 'mute');
          t.onunmute = () => ev(gen, 'unmute');
          t.onended = () => ev(gen, 'ended');
        });
        s.ctx.onstatechange = () => ev(gen, 'ctx:' + s.ctx.state);

        s.src = s.ctx.createMediaStreamSource(s.stream);
        const node = new AudioWorkletNode(s.ctx, 'pcm16', {numberOfInputs:1, numberOfOutputs:1, channelCount:1});
        s.node = node;
        node.port.onmessage = (e) => {
          if (e.data.pcm) post({kind:'pcm', gen: gen, b64: toB64(e.data.pcm)});
          if (e.data.flushed && node.__flush) { const f = node.__flush; node.__flush = null; f(); }
        };
        s.src.connect(node); node.connect(s.ctx.destination);
        if (stale()) { teardown(s); return; }

        live = s;
        post({kind:'started', gen: gen, text: 'rate=' + s.ctx.sampleRate + ' state=' + s.ctx.state,
              mic: (s.stream.getAudioTracks()[0] || {}).label || ''});
      } catch(e) {
        teardown(s);
        if (!stale()) post({kind:'error', gen: gen, text: e.name + ': ' + e.message});
      }
    }

    async function stopMic(gen){
      // Claim the session synchronously, before any await, so nothing that happens during the
      // flush can change which objects this stop tears down.
      let s = null;
      if (live && live.gen === gen) { s = live; live = null; }
      if (curGen === gen) curGen = null;      // a pending startMic for this generation stops itself
      let flushed = false;
      if (s && s.node) {
        flushed = await new Promise((res) => {
          const timer = setTimeout(() => res(false), 300);
          s.node.__flush = () => { clearTimeout(timer); res(true); };
          s.node.port.postMessage('flush');
        });
      }
      teardown(s);
      post({kind:'stopped', gen: gen, flushed: flushed});
    }
    </script></body></html>
"""#

    static func jsStringLiteral(_ s: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: [s])
        let arr = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        return String(arr.dropFirst().dropLast())
    }
}
