"""Exercise the real device selection code with synthetic, isolated device inventories."""
import json,os,subprocess,sys,tempfile
from pathlib import Path

source = (Path(__file__).resolve().parent / 'renew.sh').read_text()
selection = source.split('DEVICE_ID="$(python3 - ',1)[1].split("<<'PY'\n",1)[1].split('\nPY\n',1)[0]
bundle = 'app.personalflow.pff13dffad81c8'
with tempfile.TemporaryDirectory() as tmp:
    home=Path(tmp)
    owner=home/'.personal-flow'
    owner.mkdir()
    (owner/'iphone-signing-status.json').write_text(json.dumps({'device_id':'owner'}))
    stub=home/'xcrun'
    stub.write_text('#!/bin/sh\ncase " $* " in *" --device owner "*) exit 99;; esac\nprintf "%s" "$APPS"\n')
    stub.chmod(0o700)
    def check(ids,expected,previous=None,mode='--force',version="18"):
        devices=[dict(identifier=i,hardwareProperties=dict(marketingName='iPhone',reality='physical'),
                      connectionProperties=dict(pairingState='paired',tunnelState='available')) for i in ids]
        dev=home/'devices.json'
        dev.write_text(json.dumps({'result':{'devices':devices}}))
        state=home/'status.json'
        if previous:state.write_text(json.dumps({'device_id':previous}))
        else:state.unlink(missing_ok=True)
        apps={'result':{'apps':[{'bundleIdentifier':bundle,'bundleVersion':version,'version':'3.0'}]}}
        env=dict(os.environ,HOME=tmp,PATH=tmp+':'+os.environ['PATH'],APPS=json.dumps(apps))
        run=subprocess.run([sys.executable,'-',str(dev),str(state),mode],env=env,input=selection,capture_output=True,text=True)
        if expected is None:assert run.returncode!=0 and not run.stdout
        else:assert run.returncode==0 and run.stdout.strip()==expected
    check(['owner'],'')
    check(['owner','family'],'family')
    check(['other','family'],None)
    check(['family'],None,mode='--auto')
    check(['other'],'',previous='family',mode='--auto')
    check(['family','other'],'family',previous='family',mode='--auto')
    check(['family'],'',previous='family',mode='--auto',version="19")
print('Seven renewal selection cases passed.')
