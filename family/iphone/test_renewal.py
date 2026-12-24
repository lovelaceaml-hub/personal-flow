"""Exercise the real device selection code with synthetic, isolated device inventories."""
import json,os,subprocess,sys,tempfile
from pathlib import Path

source = (Path(__file__).resolve().parent / 'renew.sh').read_text()
selection = source.split('DEVICE_ID="$(python3 - ',1)[1].split("<<'PY'\n",1)[1].split('\nPY\n',1)[0]
bundle = 'app.personalflow.example'
with tempfile.TemporaryDirectory() as tmp:
    home=Path(tmp)
    owner=home/'.personal-flow'
    owner.mkdir()
    (owner/'iphone-signing-status.json').write_text(json.dumps({'device_id':'owner'}))
    stub=home/'xcrun'
    stub.write_text('#!/bin/sh\ncase " $* " in *" --device owner "*) exit 99;; esac\nprintf "%s" "$APPS"\n')
    stub.chmod(0o700)
    def check(ids,expected,previous=None,mode='--force',version="28",marketing="3.1",receipt="18"):
        devices=[dict(identifier=i,hardwareProperties=dict(marketingName='iPhone',reality='physical'),
                      connectionProperties=dict(pairingState='paired',tunnelState='available')) for i in ids]
        dev=home/'devices.json'
        dev.write_text(json.dumps({'result':{'devices':devices}}))
        state=home/'status.json'
        if previous:state.write_text(json.dumps({'device_id':previous,'build':receipt,'version':'3.0' if receipt=='18' else '3.1'}))
        else:state.unlink(missing_ok=True)
        apps={'result':{'apps':[{'bundleIdentifier':bundle,'bundleVersion':version,'version':marketing}]}}
        env=dict(os.environ,TARGET_BUILD="28",TARGET_VERSION="3.1",TARGET_BUNDLE=bundle,HOME=tmp,PATH=tmp+':'+os.environ['PATH'],APPS=json.dumps(apps))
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
    check(['family','owner'],'family',previous='family',mode='--auto',version="18",marketing="3.0")
    check(['family'],'',version="18",marketing="3.0")
    check(['family'],'',previous='family',version="18",marketing="3.0",receipt="24")
    check(['family'],'',previous='family',mode='--auto',version="29",receipt="24")
    check(['family'],'',previous='family',version="28",marketing="3.0")
    check(['family'],'family',previous='family',mode='--auto',receipt="24")
    check(['family','owner'],'family',previous='family',mode='--auto',receipt="24",version="24")
    check(['family'],'',previous='family',mode='--auto',receipt="25",version="24")
    check(['family','owner'],'family',previous='family',mode='--auto',receipt="25",version="25")
    check(['family'],'',previous='family',mode='--auto',receipt="26",version="25")
    check(['family','owner'],'family',previous='family',mode='--auto',receipt="26",version="26")
    check(['family'],'',previous='family',mode='--auto',receipt="27",version="26")
    check(['family','owner'],'family',previous='family',mode='--auto',receipt="27",version="27")
    check(['family'],'',previous='family',mode='--auto',receipt="28",version="27")
print('Twenty-one renewal selection cases passed.')

# Exercise the real install and receipt branches with temporary files and fake
# tools. No signing identity, actual phone or system Keychain is used.
import plistlib
import shutil
from datetime import datetime, timezone, timedelta
with tempfile.TemporaryDirectory() as tmp:
    home = Path(tmp)
    root = home / 'Source'
    config = root / 'ios/Config'
    config.mkdir(parents=True)
    (config / 'Shared.xcconfig').write_text(
        'PF_BUNDLE_ID_PREFIX = ' + bundle + '\nMARKETING_VERSION = 3.1\nCURRENT_PROJECT_VERSION = 28\n')
    fixtures = home / 'Library/Application Support/Personal Flow Family Renewal'
    app = fixtures / 'Pending-28/Personal Flow.app'
    status = fixtures / 'iphone-signing-status.json'
    expiry = (datetime.now(timezone.utc) + timedelta(days=6)).replace(microsecond=0)
    original = {'version':'3.1','build':'27','device_id':'family',
                'expires_at':expiry.strftime('%Y-%m-%dT%H:%M:%SZ')}
    profile = {'ApplicationIdentifierPrefix':['TEST'], 'Entitlements':{},
               'ExpirationDate':expiry.replace(tzinfo=None)}
    (home / 'profile').write_bytes(plistlib.dumps(profile))
    (home / 'entitlements').write_bytes(plistlib.dumps({}))
    for label, suffix in [('App',''),('Keyboard','.keyboard'),('Widgets','.widgets')]:
        path = app if not suffix else app / ('PlugIns/PersonalFlow'+label+'.appex')
        path.mkdir(parents=True,exist_ok=True)
        (path / 'Info.plist').write_bytes(plistlib.dumps({
            'CFBundleIdentifier':bundle+suffix,'CFBundleVersion':'28','CFBundleShortVersionString':'3.1'}))
        (config / (label+'.entitlements')).write_bytes(plistlib.dumps({}))
    tool = root / 'family/iphone/renew.sh'
    tool.parent.mkdir(parents=True)
    tool.write_text(source)
    for name, body in {
        'xcodebuild':'exit 90', 'taskpolicy':'exit 90', 'osascript':'exit 90',
        'security':'cat "$HOME/profile"',
        'codesign':'if [ "$1" = "-d" ]; then cat "$HOME/entitlements"; fi',
        'xcrun':'''exec python3 "$HOME/device.py" "$@"'''
    }.items():
        fake = home / name
        fake.write_text('#!/bin/bash\nset -eu\n'+body+'\n')
        fake.chmod(0o700)
    (home/'device.py').write_text("""
import json, os, sys
from pathlib import Path
args=sys.argv
marker=Path.home()/'installed'
if 'list' in args:
    phones=[{'identifier':i,'hardwareProperties':{'marketingName':'iPhone'},
             'connectionProperties':{'pairingState':'paired','tunnelState':'available'}} for i in ('other','family')]
    data={'devices':phones}
else:
    if args[args.index('--device')+1]!='family':sys.exit(88)
    if 'install' in args:
        marker.touch()
        sys.exit(0)
    installed=marker.exists() and not os.environ.get('BAD_READBACK')
    data={'apps':[{'bundleIdentifier':os.environ['TARGET_BUNDLE'],
                   'bundleVersion':'28' if installed else '27','version':'3.1'}]}
out=json.dumps({'result':data})
dest=args[args.index('--json-output')+1]
if dest=='-':print(out)
else:Path(dest).write_text(out)
""")
    env = dict(HOME=tmp, TMPDIR=tmp+'/', PF_SIGNER_LOCKED='1', PATH=tmp+':'+os.environ['PATH'])
    status.write_text(json.dumps(original))
    cached = home / 'Library/Caches/Personal Flow Family Renewal/Build/Products/Release-iphoneos/Personal Flow.app'
    shutil.copytree(app, cached)
    def simulate(**options):
        return subprocess.run(['/bin/bash',str(tool),'--auto'],env={**env,**options},
                              capture_output=True,text=True)
    failed = simulate(BAD_READBACK='1')
    assert failed.returncode != 0 and json.loads(status.read_text()) == original and app.exists()
    assert (home/'installed').exists()
    (home/'installed').unlink()
    good = simulate()
    assert good.returncode==0, good.stderr
    receipt = json.loads(status.read_text())
    assert receipt['build']=='28' and receipt['device_id']=='family' and not app.exists()
    assert receipt['expires_at']==original['expires_at']
    assert simulate().returncode==0 and json.loads(status.read_text())==receipt
    soon = datetime.now(timezone.utc) + timedelta(hours=120)
    status.write_text(json.dumps({**receipt, 'expires_at': soon.strftime('%Y-%m-%dT%H:%M:%SZ')}))
    retried = simulate()
    assert retried.returncode == 0, retried.stderr
    assert 'Using the verified signed build' in retried.stdout
    assert json.loads(status.read_text())['expires_at'] == original['expires_at']
print('Staged updates, failed readback, unchanged expiry, idempotence and signed retry passed.')

# Exercise profile isolation with synthetic plists and a fake CMS decoder.
with tempfile.TemporaryDirectory() as tmp:
    home = Path(tmp)
    modern = home / 'Library/Developer/Xcode/UserData/Provisioning Profiles'
    legacy = home / 'Library/MobileDevice/Provisioning Profiles'
    for folder in (modern, legacy):
        folder.mkdir(parents=True)
    family_team, owner_team = 'FAMILY1234', 'OWNER12345'
    profiles = {
        modern / 'family-app.mobileprovision': (family_team, bundle),
        legacy / 'family-keyboard.mobileprovision': (family_team, bundle + '.keyboard'),
        modern / 'owner.mobileprovision': (owner_team, bundle),
        modern / 'other-app.mobileprovision': (family_team, bundle + '.other'),
        modern / 'renewed-family.mobileprovision': (family_team, bundle),
    }
    for path, (team, identifier) in profiles.items():
        path.write_bytes(plistlib.dumps({
            'TeamIdentifier': [team],
            'Entitlements': {'application-identifier': team + '.' + identifier},
            'ExpirationDate': datetime.now(timezone.utc).replace(tzinfo=None) +
                              timedelta(days=7 if path.name == 'renewed-family.mobileprovision' else 2),
        }))
    fake_security = home / 'security'
    fake_security.write_text('#!/bin/sh\ncat "$4"\n')
    fake_security.chmod(0o700)
    check = '''
import sys
from pathlib import Path
family_app, family_keyboard, owner, other, renewed = map(Path, sys.argv[1:])
assert not family_app.exists() and not family_keyboard.exists()
assert owner.is_file() and other.is_file() and renewed.is_file()
sys.exit(42)
'''
    helper = Path(__file__).resolve().with_name('refresh_profiles.py')
    result = subprocess.run(
        [sys.executable, str(helper), family_team, bundle, sys.executable, '-c', check,
         *map(str, profiles)],
        env={**os.environ, 'HOME': tmp, 'PATH': tmp + ':' + os.environ['PATH']},
        capture_output=True, text=True,
    )
    assert result.returncode == 42, result.stderr
    assert all(path.is_file() for path in profiles)
    assert not list(modern.parent.glob('.pf-family-profiles-*'))
    assert not list(legacy.parent.glob('.pf-family-profiles-*'))
print('The profile refresh isolates both cache locations and restores family profiles on build failure.')
