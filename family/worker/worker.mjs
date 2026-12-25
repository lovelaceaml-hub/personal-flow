const audioTypes = new Set(['audio/wav','audio/x-wav','audio/mp4','audio/m4a','audio/x-m4a','audio/aac'])
const routes = new Map([
  ['/audio/groq', ['groqKey','https://api.groq.com/openai/v1/audio/transcriptions',['whisper-large-v3-turbo']]],
  ['/audio/deepgram',['deepgramKey','https://api.deepgram.com/v1/listen?model=nova-3&smart_format=true&punctuate=true&mip_opt_out=true',['nova-3']]],
  ['/audio/openai',['openAIKey','https://api.openai.com/v1/audio/transcriptions',['gpt-transcribe','gpt-4o-transcribe']]],
  ['/text/groq',['groqKey','https://api.groq.com/openai/v1/chat/completions',['qwen/qwen3.8-27b','openai/gpt-oss-20b']]],
  ['/text/openai',['openAIKey','https://api.openai.com/v1/chat/completions',['gpt-6-luna','gpt-6.1-terra','gpt-5-mini','gpt-5.4-mini']]],
  ['/text/anthropic',['anthropicKey','https://api.anthropic.com/v1/messages',['claude-haiku-5-5','claude-haiku-4-5','claude-sonnet-5-5','claude-sonnet-4-6']]]
])
function requireValid(ok) { if(!ok) throw new TypeError('invalid input') }
async function makeBody(path,allowed,contentType,bytes) {
  if(path==='/audio/deepgram') {
    // Deepgram takes the file itself, without a form around it.
    const type=contentType.split(';')[0].trim().toLowerCase()
    requireValid(bytes.length>0 && audioTypes.has(type))
    return new Blob([bytes],{type})
  }
  if(path.startsWith('/audio/')) {
    requireValid(/^multipart\/form-data; *boundary=/i.test(contentType))
    const form=await new Response(bytes,{headers:{'content-type':contentType}}).formData()
    const file=form.get('file'), model=form.get('model')
    requireValid(file instanceof File && file.size>0 && audioTypes.has(file.type) && allowed.includes(model))
    const data=new FormData()
    data.set('file',file,file.type.includes('wav')?'speech.wav':'speech.m4a')
    data.set('model',model)
    if(model==='gpt-transcribe') data.set('languages[]','en')
    else { data.set('language','en'); data.set('response_format','json') }
    if(typeof form.get('prompt')==='string') data.set('prompt',form.get('prompt').slice(0,390))
    return data
  }
  const input=JSON.parse(new TextDecoder().decode(bytes))
  requireValid(allowed.includes(input.model) && Array.isArray(input.messages) && input.messages.length>0 && input.messages.length<=64)
  const messages=input.messages.map(({role,content})=>{
    requireValid(['system','user','assistant'].includes(role) && typeof content==='string')
    return {role,content}
  })
  const asked=input.max_completion_tokens??input.max_tokens
  const tokens=Math.max(1,Math.min(20480,Number.isSafeInteger(asked)?asked:1024))
  const value={model:input.model,messages}
  if(path==='/text/anthropic') {
    requireValid(typeof input.system==='string')
    value.system=input.system
    value.max_tokens=tokens
    if(['disabled','between_tools'].includes(input.thinking?.type)) value.thinking={type:input.thinking.type}
  } else if(path==='/text/openai') {
    // OpenAI refuses max_tokens and temperature here. Older phones still send them.
    value.max_completion_tokens=input.max_completion_tokens===undefined?Math.min(20480,tokens+2048):tokens
    value.reasoning_effort=input.reasoning_effort==='none'?'none':'low'
    value.store=false
  } else {
    value.max_tokens=tokens
    value.temperature=0
    if(['low','none'].includes(input.reasoning_effort)) value.reasoning_effort=input.reasoning_effort
  }
  return JSON.stringify(value)
}

const outputLimit = body => { const v=JSON.parse(body); return v.max_completion_tokens??v.max_tokens }

export function listenURL(url) {
  const fields = new URLSearchParams({model:'nova-3',encoding:'linear16',sample_rate:'16000',channels:'1',
    interim_results:'true',smart_format:'true',punctuate:'true',endpointing:'300',mip_opt_out:'true'})
  for(const term of url.searchParams.getAll('keyterm').slice(0,40)) fields.append('keyterm',term.slice(0,80))
  return 'wss://api.deepgram.com/v1/listen?'+fields
}

// Only a digest of each credential and aggregate usage live in SQLite.
const hex = b => [...new Uint8Array(b)].map(v=>v.toString(16).padStart(2,'0')).join('')
const secret = () => hex(crypto.getRandomValues(new Uint8Array(32)))
const hash = async s => hex(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(s)))
const month = () => new Date().toISOString().slice(0,7)
const deny = (code=403) => new Response(null,{status:code,headers:{'Cache-Control':'no-store'}})
const json = data => Response.json(data,{headers:{'Cache-Control':'no-store'}})
const plain = data => new Response(data,{headers:{'Cache-Control':'no-store'}})
const fresh = () => ({month:month(),spent:0,seconds:0,dictations:0,polishes:0})
// A family member: an id the owner's Mac made up, never a name, with a credential, usage and limit of its own.
const member = () => ({limit:5000000,usage:fresh(),phone:null,offer:null})
const MEMBERS=12
// A meeting's live words may last for hours. The monthly limit still ends them.
const LONGEST_STREAM=14400
const constantTime = (a,b) => {
  if(!a || !b || a.length!==64 || b.length!==64) return false
  let result=0
  for(let i=0;i<64;i++)result|=a.charCodeAt(i)^b.charCodeAt(i)
  return result===0
}
class TooLarge extends Error {}
async function readBody(req,max) {
  if(Number(req.headers.get('content-length'))>max) throw new TooLarge()
  const parts=[]
  let size=0
  for await(const bytes of req.body){size+=bytes.length;if(size>max)throw new TooLarge();parts.push(bytes)}
  const output=new Uint8Array(size)
  let n=0
  for(const part of parts){output.set(part,n);n+=part.length}
  return output
}

export default {
  async fetch(req,env) {
    const u=new URL(req.url)
    if(u.protocol!=='https:' && !['127.0.0.1','localhost'].includes(u.hostname))return deny()
    if(req.method==='GET' && u.pathname==='/health')return json({ok:true,version:2})
    const m=/^Bearer ([a-f0-9]{64})$/.exec(req.headers.get('authorization')||'')
    if(!m || !env.ADMIN_HASH) return deny()
    if(u.pathname.startsWith('/admin/')&&!constantTime(await hash(m[1]),env.ADMIN_HASH))return deny()
    const id=env.FAMILY.idFromName('household-v1')
    return env.FAMILY.get(id).fetch(req)
  }
}

// One durable object per household, with every member in it. All quota admission and state changes
// run synchronously between awaits. A failed request cannot bypass the cap.
export class Household {
  constructor(state,env) {
    this.env=env
    this.sql=state.storage.sql
    this.sql.exec('CREATE TABLE IF NOT EXISTS current (id INTEGER PRIMARY KEY, value TEXT NOT NULL)')
    // Row 2 holds the members. Row 1 is from when there was one phone: it is read once and left as it was,
    // so that phone stays paired here and also after going back to the version before.
    const row=id=>{const found=this.sql.exec('SELECT value FROM current WHERE id=?',id).toArray()[0];return found&&JSON.parse(found.value)}
    this.members=row(2)?.members
    if(!this.members){
      const {phone,limit,usage}=row(1)??{}
      this.members=phone?{'00000001':{...member(),phone,limit,usage}}:{}
    }
    this.activity=new Map()
  }
  // What a member is doing now. Never stored.
  now(id){
    if(!this.activity.has(id))this.activity.set(id,{streams:new Set(),jobs:new Set(),window:0,hits:0})
    return this.activity.get(id)
  }
  save(){
    this.sql.exec('INSERT OR REPLACE INTO current(id,value) VALUES(2,?)',JSON.stringify({members:this.members}))
  }
  roll(){
    let changed=false
    for(const one of Object.values(this.members))if(one.usage.month!==month()){one.usage=fresh();changed=true}
    if(changed)this.save()
  }
  // Ends the access of one member. The usage of the month stays.
  reset(id){
    const one=this.members[id]
    one.phone=null
    one.offer=null
    const {streams,jobs}=this.now(id)
    for(const close of streams)close()
    for(const job of jobs)job.abort()
    this.save()
  }
  reserve(one,units) {
    this.roll()
    if(!Number.isSafeInteger(units)||units<1||one.usage.spent+units>one.limit)return false
    one.usage.spent+=units
    this.save()
    return true
  }
  list(){
    return {members:Object.entries(this.members).map(([id,{phone,limit,usage}])=>({id,paired:!!phone,limit,...usage}))}
  }
  async admin(path,url){
    if(path==='/admin/members')return json(this.list())
    const id=url.searchParams.get('member')??''
    if(!/^[a-f0-9]{8}$/.test(id))return deny(400)
    if(path==='/admin/invite'){
      const code=secret(),digest=await hash(code)
      if(!this.members[id]){
        if(Object.keys(this.members).length>=MEMBERS)return deny(409)
        this.members[id]=member()
      }
      this.members[id].offer={digest,until:Date.now()+300000}
      this.save()
      return plain(code)
    }
    const one=this.members[id]
    if(!one)return deny(404)
    if(path==='/admin/revoke')this.reset(id)
    else if(path==='/admin/remove'){
      this.reset(id)
      delete this.members[id]
      this.activity.delete(id)
      this.save()
    } else if(path==='/admin/limit'){
      const cents=Number(url.searchParams.get('cents')??'invalid')
      if(!Number.isSafeInteger(cents)||cents<0||cents>10000)return deny(400)
      one.limit=cents*10000
      if(one.usage.spent>=one.limit)for(const close of this.now(id).streams)close()
      this.save()
    } else return deny(404)
    return json(this.list())
  }
  async fetch(req){
    try{return await this.handle(req)}catch{return deny(502)}
  }
  async handle(req) {
    const url=new URL(req.url),path=url.pathname
    const auth=/^Bearer ([a-f0-9]{64})$/.exec(req.headers.get('authorization')||'')
    if(!auth || (req.method!=='POST' && !(req.method==='GET' && path==='/listen')))return deny()
    const id=await hash(auth[1])
    this.roll()
    if(path.startsWith('/admin/')){
      if(!constantTime(id,this.env.ADMIN_HASH))return deny()
      return this.admin(path,url)
    }
    if(path==='/pair'){
      const invited=()=>Object.keys(this.members).find(key=>{
        const offer=this.members[key].offer
        return constantTime(id,offer?.digest)&&Date.now()<offer.until
      })
      if(!invited())return deny()
      const token=secret(),digest=await hash(token)
      const key=invited()
      if(!key)return deny()
      this.reset(key)
      this.members[key].phone=digest
      this.save()
      return plain(token)
    }
    const key=Object.keys(this.members).find(key=>constantTime(id,this.members[key].phone))
    if(!key)return deny()
    const one=this.members[key],doing=this.now(key)
    if(path==='/check')return deny(204)
    if(Date.now()-doing.window>60000){doing.hits=0;doing.window=Date.now()}
    if(++doing.hits>90 || doing.jobs.size>=4)return deny(429)
    if(path==='/listen')return this.live(req,url,id,one,doing)
    if(!routes.has(path))return deny(404)
    const [service,endpoint,models]=routes.get(path)
    if(!this.env[service])return deny(503)
    const job=new AbortController()
    doing.jobs.add(job)
    try {
      const audio=path.startsWith('/audio/')
      let body
      try {
        body=await makeBody(path,models,req.headers.get('content-type')||'',await readBody(req,audio?12582912:262144))
      }catch(error){return deny(error instanceof TooLarge?413:400)}
      if(one.phone!==id||job.signal.aborted)return deny()
      // Estimates in millionths of a dollar. Reserve before upstream calls.
      // Pessimistically account for compressed files and provider fallbacks.
      const file=audio ? (service==='deepgramKey' ? body : body.get('file')) : null
      const duration=audio ? (file.type.includes('wav') ? Math.max(10,Math.ceil(file.size/32000)) : 600) : 0
      const units=audio ? duration*(service==='groqKey'?15:service==='deepgramKey'?100:200) :
        Math.ceil((new TextEncoder().encode(body).length+256+outputLimit(body)*5)*(service==='groqKey'?1:5))
      if(!this.reserve(one,units))return deny(402)
      if(audio){one.usage.seconds+=duration;one.usage.dictations++}
      else one.usage.polishes++
      this.save()
      const headers=service==='anthropicKey'?{'x-api-key':this.env[service],'anthropic-version':'2023-06-01'}:{Authorization:(service==='deepgramKey'?'Token ':'Bearer ')+this.env[service]}
      if(service==='deepgramKey')headers['Content-Type']=body.type
      if(!audio)headers['Content-Type']='application/json'
      // A stalled provider must not hold one of the four job slots.
      const timer=setTimeout(()=>job.abort(),audio?95000:40000)
      let response,data
      try {
        response=await fetch(endpoint,{method:'POST',headers,body,signal:job.signal,redirect:'manual'})
        if(!response.ok){
          await response.body?.cancel()
          // 403 tells a phone that its own access ended, and 402 that its limit is reached. A key or bill of the owner is neither.
          return deny([401,402,403].includes(response.status)?503:response.status<400?502:response.status)
        }
        data=await response.json()
      } catch {return deny(504)} finally {clearTimeout(timer)}
      if(one.phone!==id)return deny()
      if(service==='deepgramKey')return json({results:{channels:[{alternatives:[{transcript:data.results?.channels?.[0]?.alternatives?.[0]?.transcript??''}]}]}})
      if(audio)return json({text:data.text})
      if(service==='anthropicKey')return json({content:data.content?.map(c=>({type:c.type,text:c.text})),stop_reason:data.stop_reason})
      return json({choices:data.choices?.map(c=>({message:{content:c.message?.content},finish_reason:c.finish_reason}))})
    } finally {doing.jobs.delete(job)}
  }
  async live(req,url,id,one,doing){
    if(req.headers.get('upgrade')?.toLowerCase()!=='websocket'||!this.env.deepgramKey)return deny(400)
    if(doing.streams.size>=2)return deny(429)
    // One 15-second reservation at a time. Close when the next slice would
    // exceed the monthly estimate, including sockets already in progress.
    const rate=100, step=15
    if(!this.reserve(one,step*rate))return deny(402)
    one.usage.dictations++
    this.save()
    let seconds=step,bytes=0,done=false,client,remote,timer
    const start=Date.now(),period=month()
    const consumed=()=>Math.ceil(Math.max((Date.now()-start)/1000,bytes/32000,1))
    const end=()=>{
      if(done)return
      done=true
      clearInterval(timer)
      doing.streams.delete(end)
      for(const side of [client,remote]){try{side?.close(1000,'done')}catch{}}
      if(one.usage.month===period){
        const charge=Math.min(seconds,consumed())
        one.usage.spent-=(seconds-charge)*rate
        one.usage.seconds+=charge
        this.save()
      }
    }
    doing.streams.add(end)
    const admit=()=>{
      if(done)return false
      if(id!==one.phone||period!==month()||consumed()>LONGEST_STREAM){end();return false}
      while(consumed()>seconds){
        if(!this.reserve(one,step*rate)){end();return false}
        seconds+=step
      }
      return true
    }
    try {
      const backend=await fetch(listenURL(url).replace(/^wss:/,'https:'),{headers:{Upgrade:'websocket',Authorization:'Token '+this.env.deepgramKey},redirect:'manual'})
      remote=backend.webSocket
      if(!remote||!admit()){if(remote){remote.accept();remote.close(1000,'done')}end();return deny(502)}
      const pair=new WebSocketPair()
      client=pair[1]
      remote.binaryType='arraybuffer'
      client.binaryType='arraybuffer'
      remote.accept()
      client.accept()
      timer=setInterval(admit,1000)
      for(const side of [client,remote]){
        side.addEventListener('close',end)
        side.addEventListener('error',end)
      }
      client.addEventListener('message',({data})=>{
        try {
          if(typeof data==='string'){
            if(data.length>256 || !['CloseStream','Finalize','KeepAlive'].includes(JSON.parse(data).type))return end()
          }else{
            if(!(data instanceof ArrayBuffer)||data.byteLength>1048576)return end()
            bytes+=data.byteLength
          }
          if(admit())remote.send(data)
        }catch{end()}
      })
      remote.addEventListener('message',({data})=>{
        try{if(!done&&typeof data==='string')client.send(data)}catch{end()}
      })
      return new Response(null,{status:101,webSocket:pair[0]})
    }catch{end();return deny(502)}
  }
}
