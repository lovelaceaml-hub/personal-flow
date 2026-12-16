"""Exercise the Hub installer without an account or any owner secrets."""
import hashlib,json,tempfile,subprocess as sp
from pathlib import Path
from unittest.mock import patch
import deploy

def verify(multiple=False):
    with tempfile.TemporaryDirectory() as td:
        payload={"owner":"abcdef"*10+"1234","deepgramKey":"test-deepgram","groqKey":"test-groq","githubToken":"never-send","gistAESKeyBase64":"never-send"}
        calls=[]
        def run(cmd,**kwargs):
            action=cmd[3:]
            calls.append(action[0])
            assert "test-deepgram" not in str(cmd) and "test-groq" not in str(kwargs["env"])
            assert "never-send" not in str(kwargs)
            value=""
            if action[0]=="whoami":value=json.dumps({"accounts":[{"id":"f"*32}]*(2 if multiple else 1)})
            if action[0]=="deploy":
                name=(Path(td)/"wrangler.toml").read_text().split('"')[1]
                value="  https://"+name+".family.workers.dev\n"
            if action[0]=="secret":
                assert action==["secret","bulk"]
                keys=json.loads(kwargs["input"])
                assert keys["ADMIN_HASH"]==hashlib.sha256(payload["owner"].encode()).hexdigest()
                assert set(keys)=={"ADMIN_HASH","deepgramKey","groqKey"}
            return sp.CompletedProcess(cmd,0,value.encode(),b"")
        with patch.object(deploy.subprocess,"run",side_effect=run):
            try:
                result=deploy.setup(payload,Path(td))
                assert not multiple and result["host"].endswith(".family.workers.dev")
                assert calls==["login","whoami","deploy","secret","logout"]
            except deploy.Stop as err:
                assert multiple and str(err)=="account"
                assert calls==["login","whoami","logout"]

if __name__=="__main__":
    verify()
    verify(True)
    print("Deployment handoff, multiple-account protection and secret selection passed.")
