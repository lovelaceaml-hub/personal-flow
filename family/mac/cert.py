"""One Mac's local TLS identity. The private key goes directly to the Keychain helper via pipe."""
import datetime as dt, sys, json, re, os, stat
from cryptography import x509
from cryptography.hazmat.primitives import hashes,serialization
from cryptography.hazmat.primitives.asymmetric import ec

if not stat.S_ISFIFO(os.fstat(1).st_mode) and not stat.S_ISSOCK(os.fstat(1).st_mode):
    sys.exit("Use Family Setup.")
host=sys.argv[1]
if not re.fullmatch(r'[A-Za-z0-9-]{1,63}\.local',host):sys.exit('Invalid local host')
key=ec.generate_private_key(ec.SECP256R1())
now=dt.datetime.now(dt.timezone.utc)
name=x509.Name([x509.NameAttribute(x509.NameOID.COMMON_NAME,host)])
cert=(x509.CertificateBuilder().subject_name(name).issuer_name(name)
    .public_key(key.public_key()).serial_number(x509.random_serial_number())
    .not_valid_before(now-dt.timedelta(minutes=5)).not_valid_after(now+dt.timedelta(days=365))
    .add_extension(x509.BasicConstraints(ca=False,path_length=None),critical=True)
    .add_extension(x509.SubjectAlternativeName([x509.DNSName(host)]),critical=False)
    .add_extension(x509.ExtendedKeyUsage([x509.ExtendedKeyUsageOID.SERVER_AUTH]),critical=False)
    .sign(key,hashes.SHA256()))
print(json.dumps(dict(host=host,cert=cert.public_bytes(serialization.Encoding.PEM).decode(),
    key=key.private_bytes(serialization.Encoding.PEM,serialization.PrivateFormat.PKCS8,serialization.NoEncryption()).decode())))
