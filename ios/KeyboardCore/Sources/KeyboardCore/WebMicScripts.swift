import Foundation

/// The JavaScript that captures audio inside the keyboard's hidden WKWebView.
///
/// Kept platform-neutral (plain strings) so the resampler in `worklet` can be unit-tested
/// on the Mac in JavaScriptCore, while `WebMicRecorder` (iOS only) loads `page`.
enum WebMicScripts {
    /// AudioWorkletProcessor: averages the input down to 16 kHz mono and posts Int16 chunks
    /// of 1600 samples (100 ms). Runs on the audio render thread, which WebKit does not
    /// throttle the way it throttles a hidden page's main thread.
    static let worklet = #"""
    class PCM16 extends AudioWorkletProcessor {
      constructor(){ super(); this.ratio = sampleRate/16000; this.acc=0; this.cnt=0; this.pos=0;
        this.buf = new Int16Array(1600); this.n = 0;
        this.port.onmessage = (e) => { if (e.data === 'flush') { this.flush(); this.port.postMessage({flushed:true}); } };
      }
      flush(){ if (this.n > 0) { this.port.postMessage({pcm: this.buf.slice(0, this.n)}); this.n = 0; } }
      process(inputs){
        const ch = inputs[0] && inputs[0][0];
        if (ch) {
          for (let i = 0; i < ch.length; i++) {
            this.acc += ch[i]; this.cnt++; this.pos += 1;
            if (this.pos >= this.ratio) {
              let v = this.acc / this.cnt; this.acc = 0; this.cnt = 0; this.pos -= this.ratio;
              v = Math.max(-1, Math.min(1, v));
              this.buf[this.n++] = v < 0 ? v * 0x8000 : v * 0x7FFF;
              if (this.n === this.buf.length) { this.port.postMessage({pcm: this.buf.slice(0)}); this.n = 0; }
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
    }

    private static let pageTemplate = #"""
<!doctype html><html><body><script>
    // Capture runs in an AudioWorklet (audio render thread). The old ScriptProcessor ran on
    // the page's main thread, which WebKit throttles for a hidden view, dropping audio.
    const WORKLET = __WORKLET__;
    let stream=null, ctx=null, src=null, node=null, flushWaiter=null;
    function post(o){ window.webkit.messageHandlers.mic.postMessage(o); }
    function toB64(int16){ const u8=new Uint8Array(int16.buffer, int16.byteOffset, int16.byteLength); let s=''; for(let i=0;i<u8.length;i+=0x8000){ s+=String.fromCharCode.apply(null,u8.subarray(i,i+0x8000)); } return btoa(s); }
    async function startMic(synthHz){
      try {
        if (synthHz) {
          // TEST ONLY: a synthetic tone instead of the microphone (simulator tests).
          const sctx = new (window.AudioContext||window.webkitAudioContext)();
          const osc = sctx.createOscillator(); osc.frequency.value = synthHz;
          const g = sctx.createGain(); g.gain.value = 0.5;
          const dest = sctx.createMediaStreamDestination(); osc.connect(g); g.connect(dest); osc.start();
          stream = dest.stream;
        } else stream = await navigator.mediaDevices.getUserMedia({audio:{echoCancellation:false, noiseSuppression:false, autoGainControl:true, channelCount:1}});
        ctx = new (window.AudioContext||window.webkitAudioContext)();
        const url = URL.createObjectURL(new Blob([WORKLET], {type:'application/javascript'}));
        await ctx.audioWorklet.addModule(url);
        try { await ctx.resume(); } catch(e) {}
        src = ctx.createMediaStreamSource(stream);
        node = new AudioWorkletNode(ctx, 'pcm16', {numberOfInputs:1, numberOfOutputs:1, channelCount:1});
        node.port.onmessage = (e) => {
          if (e.data.pcm) post({kind:'pcm', b64: toB64(e.data.pcm)});
          if (e.data.flushed && flushWaiter) { const f = flushWaiter; flushWaiter = null; f(); }
        };
        src.connect(node); node.connect(ctx.destination);
        post({kind:'started', text: 'rate=' + ctx.sampleRate});
      } catch(e) { post({kind:'error', text: e.name + ': ' + e.message}); }
    }
    async function stopMic(){
      try {
        if (node) { await new Promise((res) => { flushWaiter = res; node.port.postMessage('flush'); setTimeout(res, 300); }); }
        if (node) node.disconnect(); if (src) src.disconnect();
        if (stream) stream.getTracks().forEach(t => t.stop());
        if (ctx) ctx.close();
      } catch(e) {}
      stream=null; ctx=null; src=null; node=null;
      post({kind:'stopped'});
    }
    </script></body></html>
"""#

    static func jsStringLiteral(_ s: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: [s])
        let arr = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        return String(arr.dropFirst().dropLast())
    }
}
