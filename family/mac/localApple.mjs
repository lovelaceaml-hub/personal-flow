import {spawn,execFileSync} from 'node:child_process'
import {EventEmitter,once} from 'node:events'
import {X509Certificate} from 'node:crypto'
import {Pairing,relay} from './relay.mjs'
const host=execFileSync('/usr/sbin/scutil',['--get','LocalHostName']).toString().trim().toLowerCase()+'.local'
const tls=JSON.parse(execFileSync('python3',['cert.py',host]))
const remote=new EventEmitter()
remote.readyState=1
remote.send=()=>remote.emit('message',Buffer.from('received'),false)
remote.terminate=()=>{}
const pair=new Pairing(null,()=>{})
const server=relay({tls,keys:{deepgramKey:'synthetic'},pair,allow:s=>s.remoteAddress===s.localAddress,connect:()=>remote})
server.listen(48453,'0.0.0.0')
await once(server,'listening')
const child=spawn(process.argv[2],[],{timeout:25000,stdio:['pipe','inherit','ignore']})
child.stdin.end('pf-family-v1|'+host+'|'+new X509Certificate(tls.cert).fingerprint256.replaceAll(':','').toLowerCase()+'|'+pair.invite())
const [code]=await once(child,'exit')
server.closeAllConnections()
server.close()
process.exit(code??10)
