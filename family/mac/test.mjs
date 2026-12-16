import test from 'node:test'
import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {EventEmitter,once} from 'node:events'
import {request} from 'node:https'
import {WebSocket} from 'ws'
import {fresh, Pairing, relay} from './relay.mjs'

const tls=JSON.parse(execFileSync(process.env.PF_FAMILY_PYTHON||'python3',['cert.py','test.local']))
const fake={groqKey:fresh(),anthropicKey:fresh(),openAIKey:fresh(),deepgramKey:fresh()}
const ssl={ca:tls.cert,servername:'test.local'}
test('one invitation, five minutes, revocation and restart',()=>{
  let now=10,stored
  const p=new Pairing(null,value=>{stored=value},()=>now)
  const old=p.invite()
  now+=300000
  assert.equal(p.consume(old),null)
  const a=p.invite(),b=p.invite()
  assert.equal(p.consume(a),null)
  const first=p.consume(b)
  assert(p.allows(first))
  assert(!p.allows(b))
  assert.equal(p.consume(b),null)
  assert.notEqual(first,stored)
  assert(new Pairing(stored,()=>{}).allows(first))
  const second=p.consume(p.invite())
  assert(!p.allows(first))
  assert(p.allows(second))
  p.replace(null)
  assert(!p.allows(second))
})
test('TLS pairing, scoped access, upload, live audio and disconnect',{timeout:12000},async t=>{
  const pair=new Pairing(null,()=>{})
  const outbound=[]
  let streamURL
  const remote=new EventEmitter()
  remote.readyState=WebSocket.OPEN
  remote.send=(d,o)=>{ if(o.binary)remote.emit('message',Buffer.from('{"type":"Results"}'),false) }
  remote.terminate=()=>{remote.closed=true}
  const server=relay({tls,keys:fake,pair,allow:s=>s.remoteAddress==='127.0.0.1',
    send:async (url,req)=>{outbound.push([url,req]);return new Response(JSON.stringify({choices:[{message:{content:'ok'}}],text:'ok',internal:'drop'}))},
    connect:(url,opts)=>{streamURL=url;assert.equal(opts.headers.Authorization,'Token '+fake.deepgramKey);return remote}})
  server.listen(0,'127.0.0.1')
  await once(server,'listening')
  const port=server.address().port
  t.after(()=>{server.closeAllConnections();server.close()})
  function post(path,token,body='',type='application/json'){
    return new Promise((resolve,reject)=>{
      const q=request({host:'127.0.0.1',port,path,...ssl,method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':type}},res=>{
        const chunks=[]
        res.on('data',d=>chunks.push(d))
        res.on('end',()=>resolve([res.statusCode,Buffer.concat(chunks).toString()]))
      })
      q.on('error',reject)
      q.end(body)
    })
  }
  const code=pair.invite()
  assert.equal((await post('/check',code))[0],403)
  const [status,token]=await post('/pair',code)
  assert.equal(status,200)
  assert.equal((await post('/pair',code))[0],403)
  assert.equal((await post('/check',token))[0],204)
  assert.equal((await post('/sync',token))[0],404)
  assert.equal((await post('/text/groq',token,'{}'))[0],400)
  assert.equal(outbound.length,0)
  const text=JSON.stringify({model:'gpt-6-luna',messages:[{role:'user',content:'synthetic'}],store:true,tools:['any'],max_tokens:999999})
  const [ok,reply]=await post('/text/openai',token,text)
  assert.equal(ok,200)
  assert(!reply.includes('internal'))
  const [dest,{headers,body}]=outbound[0]
  assert.equal(dest,'https://api.openai.com/v1/chat/completions')
  assert.equal(headers.Authorization,'Bearer '+fake.openAIKey)
  assert.equal(JSON.parse(body).max_tokens,4096)
  assert.equal(JSON.parse(body).store,false)
  assert(!JSON.parse(body).tools)
  const form=new FormData()
  form.set('file',new Blob(['fixture'],{type:'audio/wav'}),'local-name.wav')
  form.set('model','whisper-large-v3-turbo')
  const encoded=new Response(form)
  assert.equal((await post('/audio/groq',token,Buffer.from(await encoded.arrayBuffer()),encoded.headers.get('content-type')))[0],200)
  assert.equal(outbound[1][1].body.get('file').name,'speech.wav')
  const ws=new WebSocket('wss://127.0.0.1:'+port+'/listen?mip_opt_out=false&keyterm=fixture',{...ssl,headers:{Authorization:'Bearer '+token}})
  await once(ws,'open')
  assert.equal(new URL(streamURL).searchParams.get('mip_opt_out'),'true')
  const received=once(ws,'message')
  ws.send(Buffer.alloc(320))
  assert.equal(JSON.parse((await received)[0]).type,'Results')
  const closed=once(ws,'close')
  pair.replace(null)
  await closed
  assert.equal((await post('/check',token))[0],403)
  assert(remote.closed)
})
