import {createServer} from 'node:https'
import {timingSafeEqual,randomBytes,createHash} from 'node:crypto'
import {WebSocketServer,WebSocket} from 'ws'

const audioTypes = new Set(['audio/wav','audio/x-wav','audio/mp4','audio/m4a','audio/x-m4a','audio/aac'])
const routes = new Map([
  ['/audio/groq', ['groqKey','https://api.groq.com/openai/v1/audio/transcriptions',['whisper-large-v3-turbo']]],
  ['/audio/openai',['openAIKey','https://api.openai.com/v1/audio/transcriptions',['gpt-transcribe','gpt-4o-transcribe']]],
  ['/text/groq',['groqKey','https://api.groq.com/openai/v1/chat/completions',['qwen/qwen3.8-27b','openai/gpt-oss-20b']]],
  ['/text/openai',['openAIKey','https://api.openai.com/v1/chat/completions',['gpt-6-luna','gpt-6.1-terra','gpt-5-mini','gpt-5.4-mini']]],
  ['/text/anthropic',['anthropicKey','https://api.anthropic.com/v1/messages',['claude-haiku-5-5','claude-haiku-4-5','claude-sonnet-5-5','claude-sonnet-4-6']]]
])
export const fresh = () => randomBytes(32).toString('hex')
const equal = (value,expected) => typeof value==='string' && /^[a-f0-9]{64}$/.test(value)
  && expected?.length===64 && timingSafeEqual(Buffer.from(value),Buffer.from(expected))
const digest = value=>createHash('sha256').update(value).digest('hex')

export class Pairing {
  constructor(saved,save,now=Date.now) {
    this.active = saved
    this.save = save
    this.now = now
  }
  invite() {
    const code=fresh()
    this.offer={code,until:this.now()+300000}
    return code
  }
  consume(code) {
    const offer=this.offer
    if (!offer || this.now()>=offer.until || !equal(code,offer.code)) return null
    this.offer=null
    const phone=fresh()
    this.replace(digest(phone))
    return phone
  }
  replace(value) {
    this.save(value)
    this.active=value
    this.offer=null
    this.onChange?.()
  }
  allows(value) { return !!this.active && typeof value==='string' && equal(digest(value),this.active) }
}

function requireValid(ok) { if(!ok) throw new TypeError('invalid input') }
async function makeBody(path,allowed,contentType,bytes) {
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
  const input=JSON.parse(bytes)
  requireValid(allowed.includes(input.model) && Array.isArray(input.messages) && input.messages.length>0 && input.messages.length<=16)
  const messages=input.messages.map(({role,content})=>{
    requireValid(['system','user','assistant'].includes(role) && typeof content==='string')
    return {role,content}
  })
  const value={model:input.model,messages,max_tokens:Math.max(1,Math.min(4096,Number.isSafeInteger(input.max_tokens)?input.max_tokens:1024))}
  if(path==='/text/anthropic') {
    requireValid(typeof input.system==='string')
    value.system=input.system
  } else {
    value.temperature=0
    if(path==='/text/openai') value.store=false
    if(['low','none'].includes(input.reasoning_effort)) value.reasoning_effort=input.reasoning_effort
  }
  return JSON.stringify(value)
}

export function listenURL(url) {
  const fields = new URLSearchParams({model:'nova-3',encoding:'linear16',sample_rate:'16000',channels:'1',
    interim_results:'true',smart_format:'true',punctuate:'true',endpointing:'300',mip_opt_out:'true'})
  for(const term of url.searchParams.getAll('keyterm').slice(0,40)) fields.append('keyterm',term.slice(0,80))
  return 'wss://api.deepgram.com/v1/listen?'+fields
}

export function relay({tls,keys,pair,allow,send=fetch,connect=(url,opts)=>new WebSocket(url,opts)}) {
  const live=new Set(),pending=new Set()
  const invalidate=()=>{for(const ws of live) ws.terminate();for(const job of pending)job.abort()}
  pair.onChange=invalidate
  let period=Date.now(),used=0
  function limited(){
    if(Date.now()-period>60000){period=Date.now();used=0}
    return ++used>90 || pending.size>=4
  }
  const auth=req=>/^Bearer ([a-f0-9]{64})$/.exec(req.headers.authorization || '')?.[1]
  const server=createServer({...tls,minVersion:'TLSv1.2',requestTimeout:30000,headersTimeout:10000},async(req,res)=>{
    res.setHeader('cache-control','no-store')
    const finish=(status,data='')=>{if(!res.writableEnded&&!res.destroyed){res.writeHead(status);res.end(data)}}
    const path=req.url
    if(!allow(req.socket) || req.method!=='POST')return finish(403)
    const key=auth(req)
    if(path==='/pair'){
      try {const value=pair.consume(key);return value?finish(200,value):finish(403)}
      catch {return finish(503)}
    }
    if(!pair.allows(key))return finish(403)
    if(path==='/check')return finish(204)
    if(!routes.has(path))return finish(404)
    if(limited())return finish(429)
    const [name,dest,models]=routes.get(path)
    if(!keys[name])return finish(503)
    const job=new AbortController()
    pending.add(job)
    const timer=setTimeout(()=>job.abort(),90000)
    res.on('close',()=>job.abort())
    try {
      const chunks=[]
      let length=0
      for await(const chunk of req){
        length+=chunk.length
        if(length>(path.startsWith('/audio/')?25000000:196608))return finish(413)
        chunks.push(chunk)
      }
      let body
      try {body=await makeBody(path,models,req.headers['content-type']||'',Buffer.concat(chunks))}
      catch {return finish(400)}
      if(!pair.allows(key) || job.signal.aborted)return finish(403)
      const headers=name==='anthropicKey'?{'x-api-key':keys[name],'anthropic-version':'2023-06-01'}:{Authorization:'Bearer '+keys[name]}
      if(typeof body==='string')headers['Content-Type']='application/json'
      const response=await send(dest,{method:'POST',headers,body,signal:job.signal,redirect:'error'})
      if(!response.ok){
        await response.body?.cancel()
        return finish(response.status,'{"error":{"message":"Provider unavailable"}}')
      }
      const data=await response.json()
      if(!pair.allows(key))return finish(403)
      res.setHeader('Content-Type','application/json')
      if(path.startsWith('/audio/'))return finish(200,JSON.stringify({text:data.text}))
      if(name==='anthropicKey')return finish(200,JSON.stringify({content:data.content?.map(c=>({type:c.type,text:c.text})),model:data.model}))
      return finish(200,JSON.stringify({choices:data.choices?.map(c=>({message:{content:c.message?.content}})),model:data.model}))
    }catch{return finish(502)}
    finally {clearTimeout(timer);pending.delete(job)}
  })
  server.maxConnections=12
  server.on('clientError',(_,s)=>s.destroy())
  const wss=new WebSocketServer({noServer:true,maxPayload:1024*1024,perMessageDeflate:false})
  server.on('upgrade',(req,socket,head)=>{
    socket.on('error',()=>socket.destroy())
    if(!allow(socket)||!pair.allows(auth(req))||!keys.deepgramKey||live.size>=2||limited()
      || !/^\/listen(\?|$)/.test(req.url))return socket.destroy()
    const upstream=listenURL(new URL(req.url,'https://family.invalid'))
    wss.handleUpgrade(req,socket,head,client=>{
      live.add(client)
      const remote=connect(upstream,{headers:{Authorization:'Token '+keys.deepgramKey},handshakeTimeout:10000,followRedirects:false})
      const queue=[]
      let total=0,done=false
      const timer=setTimeout(()=>stop(),15*60000)
      function stop() {
        if(done)return
        done=true
        clearTimeout(timer)
        live.delete(client)
        queue.length=0
        client.terminate()
        remote.terminate()
      }
      for(const ws of [client,remote]) {ws.on('error',stop);ws.on('close',stop)}
      remote.on('open',()=>{for(const [d,binary] of queue)remote.send(d,{binary});queue.length=0})
      client.on('message',(data,binary)=>{
        if(!binary) {
          try {if(!['CloseStream','Finalize','KeepAlive'].includes(JSON.parse(data).type))return stop()}
          catch {return stop()}
        }
        total+=data.length
        if(total>30000000||remote.bufferedAmount>2000000)return stop()
        if(remote.readyState===WebSocket.OPEN)remote.send(data,{binary})
        else if(total<=1500000)queue.push([data,binary])
        else stop()
      })
      remote.on('message',(data,binary)=>{
        if(!binary&&client.readyState===WebSocket.OPEN)client.send(data,{binary:false})
      })
    })
  })
  server.on('close',invalidate)
  return server
}
