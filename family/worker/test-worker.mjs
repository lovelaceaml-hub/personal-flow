import assert from "node:assert/strict"
import {createRequire} from "node:module"
import {createHash,randomBytes} from "node:crypto"
import {once} from "node:events"
const {Miniflare,convertV4MiniflareOptions}=createRequire(import.meta.url)("miniflare")
const admin=randomBytes(32).toString('hex')
const key=randomBytes(32).toString('hex')
const mf=new Miniflare(convertV4MiniflareOptions({workers:[
  {name:'test',modules:true,scriptPath:'worker.mjs',compatibilityDate:"2026-06-01",durableObjects:{FAMILY:{className:'Household',useSQLite:true}},
    bindings:{ADMIN_HASH:createHash('sha256').update(admin).digest('hex'),openAIKey:key,anthropicKey:key,groqKey:key,deepgramKey:key},
    outboundService:'fake'},
  {name:'fake',modules:true,compatibilityDate:'2026-06-01',bindings:{TEST:key},script:`
    export default {async fetch(req,env) {
      if(req.headers.get('upgrade')==='websocket'){
        if(req.headers.get('authorization')!=='Token '+env.TEST||new URL(req.url).searchParams.get("mip_opt_out")!=="true")return new Response(null,{status:403})
        const pair=new WebSocketPair()
        pair[1].accept()
        pair[1].addEventListener('message',event=>pair[1].send('ok'))
        return new Response(null,{status:101,webSocket:pair[0]})
      }
      if(req.headers.get('authorization')!=='Bearer '+env.TEST && req.headers.get('x-api-key')!==env.TEST)return new Response(null,{status:403})
      if(req.url.endsWith('transcriptions')){
        const form=await req.formData()
        if(!form.get('file')||form.get('model')!=='whisper-large-v3-turbo')return new Response(null,{status:400})
        return Response.json({text:'sample',internal:'must never leak'})
      }
      const body=await req.json()
      if(body.tools || (req.url.includes('openai.com')&&(body.store!==false||body.max_tokens||body.temperature!==undefined||!body.max_completion_tokens)))return new Response(null,{status:400})
      return Response.json({choices:[{message:{content:'sample'},finish_reason:'length'}],content:[{type:'text',text:'sample'}],stop_reason:body.thinking?.type,secret:env.TEST})
    }}`}
]}))
const post=async(path,token,body)=>mf.dispatchFetch('https://example.test/'+path,{method:'POST',headers:token?{Authorization:'Bearer '+token}:{},body})
async function run(){
  assert.equal((await post('admin/status')).status,403)
  assert.equal((await post('admin/invite',key)).status,403)
  let code=await (await post('admin/invite',admin)).text()
  assert.equal(code.length,64)
  assert.equal((await post('check',code)).status,403)
  const paired=await Promise.all([post('pair',code),post('pair',code)])
  assert.deepEqual(paired.map(r=>r.status).sort(),[200,403])
  const auth=await paired.find(r=>r.status===200).text()
  assert.equal(auth.length,64)
  assert.equal((await post('check',auth)).status,204)
  assert.equal((await post('sync',auth)).status,404)
  assert.equal((await post('admin/limit?cents=0',auth)).status,403)
  console.log('One-time pairing, competing claims and access separation passed.')
  const words=JSON.stringify({messages:[{role:'user',content:'short sample'}],model:'gpt-6-luna',store:true,tools:['bad']})
  assert.equal((await post('text/openai',auth,'{}')).status,400)
  let out=await post('text/openai',auth,words)
  assert.equal(out.status,200)
  assert.deepEqual(await out.json(),{choices:[{message:{content:'sample'},finish_reason:'length'}]})
  out=await post('text/anthropic',auth,JSON.stringify({model:'claude-haiku-5-5',system:'s',max_tokens:900,thinking:{type:'disabled'},messages:[{role:'user',content:'x'}]}))
  assert.deepEqual(await out.json(),{content:[{type:'text',text:'sample'}],stop_reason:'disabled'})
  assert.equal((await post('text/openai',auth,'x'.repeat(98305))).status,413)
  let form=new FormData()
  form.set('model','whisper-large-v3-turbo')
  form.set('file',new Blob([Buffer.alloc(32000)],{type:'audio/wav'}),'test.wav')
  const encoded=new Response(form)
  const recording=await mf.dispatchFetch("https://example.test/audio/groq",{method:"POST",headers:{Authorization:"Bearer "+auth,"Content-Type":encoded.headers.get('content-type')},body:new Uint8Array(await encoded.arrayBuffer())})
  assert.equal(recording.status,200)
  assert.deepEqual(await recording.json(),{text:'sample'})
  console.log('Scoped writing and speech requests passed.')
  const ws=await mf.dispatchFetch('https://example.test/listen',{headers:{Upgrade:'websocket',Authorization:'Bearer '+auth}})
  assert.equal(ws.status,101)
  const socket=ws.webSocket
  socket.accept()
  const message=once(socket,'message',{signal:AbortSignal.timeout(3000)})
  console.log("WebSocket opened")
  socket.addEventListener("close",ev=>console.log("WebSocket close",ev.code))
  socket.send(new Uint8Array(640).buffer)
  assert.equal((await message)[0].data,'ok')
  console.log('Received live result')
  const closed=once(socket,'close',{signal:AbortSignal.timeout(3000)})
  await post('admin/limit?cents=0',admin)
  await closed
  assert.equal((await post('text/openai',auth,words)).status,402)
  const status=await (await post('admin/status',admin)).json()
  assert.equal(status.polishes,2)
  assert.equal(status.dictations,2)
  assert(status.spent>0 && status.seconds>0 && status.paired)
  assert(!JSON.stringify(status).includes('sample'))
  const reset=await (await post('admin/revoke',admin)).json()
  assert.equal(reset.paired,false)
  assert.equal(reset.spent,status.spent)
  assert.equal((await post('check',auth)).status,403)
  console.log('Live WebSocket, budget cutoff, usage counters and revocation passed.')
}
try{await run()}finally{await mf.dispose()}
