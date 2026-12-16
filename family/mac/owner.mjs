import {execFileSync,spawnSync} from 'node:child_process'
import {networkInterfaces,homedir} from 'node:os'
import {createServer,createConnection} from 'node:net'
import {X509Certificate} from 'node:crypto'
import {join} from 'node:path'
import {mkdirSync,unlinkSync,chmodSync} from 'node:fs'
import {Pairing,relay} from './relay.mjs'

process.umask(0o077)
process.chdir(import.meta.dirname)
const dir=join(homedir(),'Library/Application Support/Personal Flow Family')
const sock=join(dir,'control.sock')
const helper=join(import.meta.dirname,'FamilyControl')
const cmd=process.argv[2]
function fail(){ console.error('Family setup unavailable. Check the Mac Keychain, Wi-Fi and the setup guide.');process.exit(1) }
process.on('uncaughtException',fail)
process.on('unhandledRejection',fail)
const stdio=['pipe','pipe','ignore']
const call=(file,args,input)=>execFileSync(file,args,{input,stdio,timeout:30000})
function credentials(){
  const c=JSON.parse(call('/usr/bin/security',['find-generic-password','-s','com.anthony.personalflow.cloud','-a','cloud-config-v1','-w']))
  const {deepgramKey,groqKey,openAIKey,anthropicKey}=c
  if(!deepgramKey || !(groqKey || openAIKey))throw Error()
  return {deepgramKey,groqKey,openAIKey,anthropicKey}
}
function isLAN(socket){
  const ip=socket.remoteAddress,local=socket.localAddress
  if(!ip || !/^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)/.test(ip))return false
  const num=a=>a.split('.').reduce((n,b)=>(n<<8)+Number(b),0)
  return Object.entries(networkInterfaces()).some(([name,entries])=>/^en\d+$/.test(name)&&entries.some(e=>
     e.family==='IPv4'&&e.address===local&&!e.internal&&((num(ip)^num(local))&num(e.netmask))===0))
}
function store(state){call(helper,['save'],JSON.stringify(state))}
function identity(create){
  const out=spawnSync(helper,['get'],{stdio,timeout:20000})
  if(out.status!==0 && out.status!==44) throw Error()
  let state=out.status===0 ? JSON.parse(out.stdout):null
  if(!state&&!create)return null
  const host=call('/usr/sbin/scutil',['--get','LocalHostName']).toString().trim().toLowerCase()+'.local'
  if(!state || state.host!==host || Date.parse(new X509Certificate(state.cert).validTo)<Date.now()+3600000){
    if(!create) return null
    state=JSON.parse(call(process.env.PF_FAMILY_PYTHON,['cert.py',host]))
    store(state)
  }
  return state
}
function start(){
  mkdirSync(dir,{recursive:true,mode:0o700})
  try{unlinkSync(sock)}catch(e){if(e.code!=='ENOENT')throw e}
  let pair,server,identityInfo,expires
  function close(){
    clearTimeout(expires)
    server?.close()
    server?.closeAllConnections()
    server=null
    pair=null
  }
  function open(create){
    if(server)return true
    const info=identity(create)
    if(!info || (!create && !info.active))return false
    const keys=credentials()
    identityInfo=info
    pair=new Pairing(info.active,value=>{store({...info,active:value});info.active=value})
    server=relay({tls:{key:info.key,cert:info.cert},keys,pair,allow:isLAN})
    server.on('error',fail)
    server.listen(48453,'0.0.0.0')
    return true
  }
  const control=createServer(client=>{
    client.on('error',()=>client.destroy())
    client.setTimeout(5000,()=>client.destroy())
    client.once('data',data=>{
      try{
        switch(data.toString().trim()){
        case 'pair': {
          open(true)
          const pin=new X509Certificate(identityInfo.cert).fingerprint256.replaceAll(':','').toLowerCase()
          const code=pair.invite()
          clearTimeout(expires)
          expires=setTimeout(()=>{if(!pair?.active)close()},300100)
          const show=()=>client.end('pf-family-v1|'+identityInfo.host+'|'+pin+'|'+code)
          if(server.listening)show()
          else server.once('listening',show)
          break
        }
        case 'revoke': {
          if(pair)pair.replace(null)
          else {
            const previous=identity(false)
            if(previous)store({...previous,active:null})
          }
          close()
          client.end('revoked')
          break
        }
        case 'status':client.end(pair?.active?'paired':server?'waiting':'idle');break
        default:client.end('invalid')
        }
      }catch{client.end('unavailable')}
    })
  })
  control.listen(sock,()=>chmodSync(sock,0o600))
  try{open(false)}catch{/* Keep the local controls usable if Keychain was locked during login. */}
}
if(cmd==='serve') start()
else if(cmd==='preflight'){
  const k=credentials()
  console.log('Ready for live speech, transcription and writing. Provider count:',Object.values(k).filter(Boolean).length)
}
else if(['pair','revoke','status'].includes(cmd)){
  const client=createConnection(sock,()=>client.write(cmd))
  const chunks=[]
  client.on('error',fail)
  client.on('data',part=>chunks.push(part))
  client.on('end',()=>{
    const value=Buffer.concat(chunks)
    if(cmd==='pair'){
      if(!value.toString().startsWith('pf-family-v1|'))fail()
      const result=spawnSync(helper,['show'],{input:value,stdio,timeout:310000})
      if(result.status!==0)fail()
    }else if(['paired','waiting','idle','revoked'].includes(value.toString()))console.log(value.toString())
    else fail()
  })
}else fail()
