import assert from "node:assert/strict"
import {createRequire} from "node:module"
import {createHash,randomBytes} from "node:crypto"
import {once} from "node:events"
import {readFileSync} from "node:fs"
const {Miniflare,convertV4MiniflareOptions}=createRequire(import.meta.url)("miniflare")
const admin=randomBytes(32).toString('hex')
const key=randomBytes(32).toString('hex')
const digest=value=>createHash('sha256').update(value).digest('hex')
// The phone paired with the version before, which knew only one, with the state that version stored.
const earlier=randomBytes(32).toString('hex')
const before={limit:3000000,usage:{month:new Date().toISOString().slice(0,7),spent:1200,seconds:12,dictations:1,polishes:0},phone:digest(earlier),offer:null}
const withState=`import worker,{Household as Current} from './worker.mjs'
export default worker
export class Household extends Current {
  constructor(state,env){
    state.storage.sql.exec('CREATE TABLE IF NOT EXISTS current (id INTEGER PRIMARY KEY, value TEXT NOT NULL)')
    state.storage.sql.exec('INSERT OR IGNORE INTO current(id,value) VALUES(1,?)',env.BEFORE)
    super(state,env)
  }
}`
const bindings={ADMIN_HASH:digest(admin),openAIKey:key,anthropicKey:key,groqKey:key,deepgramKey:key}
const mf=new Miniflare(convertV4MiniflareOptions({workers:[
  {name:'test',modules:true,scriptPath:'worker.mjs',compatibilityDate:"2026-06-01",durableObjects:{FAMILY:{className:'Household',useSQLite:true}},
    bindings,outboundService:'fake'},
  {name:'updated',modules:[{type:'ESModule',path:'state.mjs',contents:withState},{type:'ESModule',path:'worker.mjs',contents:readFileSync('worker.mjs','utf8')}],
    compatibilityDate:"2026-06-01",durableObjects:{FAMILY:{className:'Household',useSQLite:true}},
    bindings:{...bindings,BEFORE:JSON.stringify(before)},outboundService:'fake'},
  {name:'fake',modules:true,compatibilityDate:'2026-06-01',bindings:{TEST:key},script:`
    export default {async fetch(req,env) {
      if(req.headers.get('upgrade')==='websocket'){
        if(req.headers.get('authorization')!=='Token '+env.TEST||new URL(req.url).searchParams.get("mip_opt_out")!=="true")return new Response(null,{status:403})
        const pair=new WebSocketPair()
        pair[1].accept()
        pair[1].addEventListener('message',event=>pair[1].send('ok'))
        return new Response(null,{status:101,webSocket:pair[0]})
      }
      if(req.url.startsWith('https://api.deepgram.com/')){
        if(req.headers.get('authorization')!=='Token '+env.TEST||!req.url.includes('mip_opt_out=true')||req.headers.get('content-type')!=='audio/wav')return new Response(null,{status:400})
        return Response.json({metadata:'must never leak',results:{channels:[{alternatives:[{transcript:'sample'}]}]}})
      }
      if(req.headers.get('authorization')!=='Bearer '+env.TEST && req.headers.get('x-api-key')!==env.TEST)return new Response(null,{status:403})
      if(req.url.endsWith('transcriptions')){
        const form=await req.formData()
        if(!form.get('file')||form.get('model')!=='whisper-large-v3-turbo')return new Response(null,{status:400})
        return Response.json({text:'sample',internal:'must never leak'})
      }
      const body=await req.json()
      if(body.messages.some(m=>m.content==='bad key'))return new Response(null,{status:401})
      if(body.tools || (req.url.includes('openai.com')&&(body.store!==false||body.max_tokens||body.temperature!==undefined||!body.max_completion_tokens)))return new Response(null,{status:400})
      return Response.json({choices:[{message:{content:'sample'},finish_reason:'length'}],content:[{type:'text',text:'sample'}],stop_reason:body.thinking?.type,secret:env.TEST})
    }}`}
]}))
const post=async(path,token,body)=>mf.dispatchFetch('https://example.test/'+path,{method:'POST',headers:token?{Authorization:'Bearer '+token}:{},body})
const members=async()=>(await (await post('admin/members',admin)).json()).members
const pair=async member=>{
  const code=await (await post('admin/invite?member='+member,admin)).text()
  return (await post('pair',code)).text()
}
const [one,two]=['0000000a','0000000b']
async function run(){
  assert.equal((await post('admin/members')).status,403)
  assert.equal((await post('admin/invite?member='+one,key)).status,403)
  assert.equal((await post('admin/invite',admin)).status,400)
  assert.equal((await post('admin/invite?member=A%20name',admin)).status,400)
  assert.equal((await post('admin/revoke?member='+one,admin)).status,404)
  let code=await (await post('admin/invite?member='+one,admin)).text()
  assert.equal(code.length,64)
  assert.equal((await post('check',code)).status,403)
  const paired=await Promise.all([post('pair',code),post('pair',code)])
  assert.deepEqual(paired.map(r=>r.status).sort(),[200,403])
  const auth=await paired.find(r=>r.status===200).text()
  assert.equal(auth.length,64)
  assert.equal((await post('check',auth)).status,204)
  assert.equal((await post('sync',auth)).status,404)
  assert.equal((await post('admin/limit?member='+one+'&cents=0',auth)).status,403)
  const other=await pair(two)
  assert.equal((await post('check',auth)).status,204)
  assert.equal((await post('check',other)).status,204)
  console.log('One-time pairing, competing claims and access separation passed.')
  const words=JSON.stringify({messages:[{role:'user',content:'short sample'}],model:'gpt-6-luna',store:true,tools:['bad']})
  assert.equal((await post('text/openai',auth,'{}')).status,400)
  let out=await post('text/openai',auth,words)
  assert.equal(out.status,200)
  assert.deepEqual(await out.json(),{choices:[{message:{content:'sample'},finish_reason:'length'}]})
  out=await post('text/anthropic',auth,JSON.stringify({model:'claude-haiku-5-5',system:'s',max_tokens:900,thinking:{type:'disabled'},messages:[{role:'user',content:'x'}]}))
  assert.deepEqual(await out.json(),{content:[{type:'text',text:'sample'}],stop_reason:'disabled'})
  assert.equal((await post('text/openai',auth,'x'.repeat(262145))).status,413)
  let form=new FormData()
  form.set('model','whisper-large-v3-turbo')
  form.set('file',new Blob([Buffer.alloc(32000)],{type:'audio/wav'}),'test.wav')
  const encoded=new Response(form)
  const recording=await mf.dispatchFetch("https://example.test/audio/groq",{method:"POST",headers:{Authorization:"Bearer "+auth,"Content-Type":encoded.headers.get('content-type')},body:new Uint8Array(await encoded.arrayBuffer())})
  assert.equal(recording.status,200)
  assert.deepEqual(await recording.json(),{text:'sample'})
  const file=await mf.dispatchFetch('https://example.test/audio/deepgram',{method:'POST',headers:{Authorization:'Bearer '+auth,'Content-Type':'audio/wav'},body:new Uint8Array(32000)})
  assert.deepEqual(await file.json(),{results:{channels:[{alternatives:[{transcript:'sample'}]}]}})
  // A key the service refuses is the owner's matter. 403 would tell the phone that its own access ended.
  assert.equal((await post('text/groq',auth,JSON.stringify({model:'qwen/qwen3.8-27b',messages:[{role:'user',content:'bad key'}]}))).status,503)
  // A long meeting with the questions before it.
  const many=[...Array(20)].map(()=>({role:'user',content:'x'.repeat(8000)}))
  assert.equal((await post('text/openai',auth,JSON.stringify({model:'gpt-6-luna',messages:many}))).status,200)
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
  await post('admin/limit?member='+one+'&cents=0',admin)
  await closed
  assert.equal((await post('text/openai',auth,words)).status,402)
  assert.equal((await post('text/openai',other,words)).status,200)
  const [status,second]=await members()
  assert.deepEqual([status.id,second.id],[one,two])
  assert.equal(status.polishes,4)
  assert.equal(status.dictations,3)
  assert(status.spent>0 && status.seconds>0 && status.paired)
  assert.deepEqual([second.polishes,second.dictations,second.limit],[1,0,5000000])
  assert(!JSON.stringify([status,second]).includes('sample'))
  const [reset]=(await (await post('admin/revoke?member='+one,admin)).json()).members
  assert.equal(reset.paired,false)
  assert.equal(reset.spent,status.spent)
  assert.equal((await post('check',auth)).status,403)
  assert.equal((await post('check',other)).status,204)
  console.log('Live WebSocket, budget cutoff, usage counters and revocation passed, each for one member only.')
  const again=await pair(two)
  assert.equal((await post('check',other)).status,403)
  assert.equal((await post('check',again)).status,204)
  await post('admin/remove?member='+two,admin)
  assert.equal((await post('check',again)).status,403)
  assert.deepEqual((await members()).map(m=>m.id),[one])
  for(let n=0;n<11;n++)assert.equal((await post('admin/invite?member='+String(n).padStart(8,'0'),admin)).status,200)
  assert.equal((await post('admin/invite?member=ffffffff',admin)).status,409)
  console.log('A new phone for one member, removal and the largest household passed.')
  const updated=await mf.getWorker('updated')
  const ask=(path,token)=>updated.fetch('https://example.test/'+path,{method:'POST',headers:{Authorization:'Bearer '+token}})
  assert.equal((await ask('check',earlier)).status,204)
  const {members:[kept]}=await (await ask('admin/members',admin)).json()
  assert.deepEqual(kept,{id:'00000001',paired:true,limit:before.limit,...before.usage})
  await ask('admin/invite?member='+one,admin)
  assert.equal((await ask('check',earlier)).status,204)
  console.log('The phone paired with the version before stays paired, with its limit and usage.')
}
try{await run()}finally{await mf.dispose()}
