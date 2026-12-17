"""Deploy the bundled family worker with interactive Cloudflare authorization.
Only a non-secret account ID and workers.dev origin are returned to the Hub.
"""
import hashlib, json, os, pathlib, re, shutil, subprocess, sys, tempfile, time
from pathlib import Path

os.umask(0o077)
class Stop(Exception):pass

def setup(payload,folder):
    # Isolate Wrangler's short-lived login and logs from other CLI profiles.
    base=Path(__file__).resolve().parent
    for item in ("wrangler.toml","worker.mjs"):
        shutil.copyfile(base/item,folder/item)
    name=re.search(r'^name = "(pf-voice-[0-9a-f]{12})"',(folder/'wrangler.toml').read_text())[1]
    homes=Path.home()/'.nvm/versions/node'
    binaries=[d/'bin' for d in homes.glob('v*') if (d/'bin/npx').is_file() and re.match(r'v\d+\.\d+\.\d+$',d.name)]
    binaries.sort(key=lambda d:tuple(map(int,d.parent.name[1:].split('.'))),reverse=True)
    bins=binaries+[Path('/opt/homebrew/bin'),Path('/usr/local/bin')]
    env={k:v for k,v in os.environ.items() if k in ['HOME','TMPDIR','USER','LOGNAME','LANG','__CF_USER_TEXT_ENCODING']}
    env.update(PATH=':'.join(map(str,bins))+':/usr/bin:/bin:/usr/sbin:/sbin',
               XDG_CONFIG_HOME=str(folder/'cfg'),WRANGLER_SEND_METRICS='false',
               WRANGLER_LOG_PATH=str(folder/'logs'),NO_COLOR='1',CI='true')
    if not shutil.which('npx',path=env['PATH']):raise Stop("node")
    def run(*args,data=None,limit=190):
        result=subprocess.run(['npx','--yes','wrangler@4.175.0',*args],input=data or b'',
            env=env,cwd=folder,capture_output=True,timeout=limit)
        if result.returncode:raise Stop(args[0])
        return result.stdout.decode()
    run('login','--scopes','account:read','user:read','workers:write','workers_scripts:write')
    try:
        users=json.loads(run('whoami','--json'))
        accounts=users.get('accounts',[])
        if payload.get('account'):
            accounts=[v for v in accounts if v['id']==payload['account']]
        if len(accounts)!=1 or not re.fullmatch(r'[a-f0-9]{32}',accounts[0]['id']):raise Stop("account")
        env['CLOUDFLARE_ACCOUNT_ID']=accounts[0]['id']
        # No domain purchases, subscription or billing API calls. A workers.dev
        # subdomain must already be activated on the user's free account.
        text=run('deploy')
        url=re.search(r'https://('+name+r'\.[a-z0-9-]{1,63}\.workers\.dev)(?:\s|/|$)',text)
        if not url or (payload.get('host') and payload['host']!=url[1]):raise Stop("host")
        keys={k:payload[k] for k in ('groqKey','anthropicKey','deepgramKey','openAIKey') if payload.get(k)}
        keys['ADMIN_HASH']=hashlib.sha256(payload['owner'].encode()).hexdigest()
        run('secret','bulk',data=json.dumps(keys).encode())
        return dict(host=url[1],account=accounts[0]['id'])
    finally:
        try:run('logout',limit=15)
        except Exception:pass

if __name__=='__main__':
    try:
        with tempfile.TemporaryDirectory(prefix='pf-cloud-auth-') as root:
            print(json.dumps(setup(json.load(sys.stdin),Path(root))))
    except Stop as reason:print(json.dumps(dict(error=str(reason))))
    except subprocess.TimeoutExpired:print('{"error":"timeout"}')
    except Exception:print('{"error":"setup"}')
