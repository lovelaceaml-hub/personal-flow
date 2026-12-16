# Personal Flow Family

This isolated variant gives one household iPhone access to the existing dictation services. Use the family tag for this phone. Keep the owner's release and deployment scripts on main.

## Owner Mac

The signed Personal Flow Family control in Applications shows the current state, creates a five-minute invitation and revokes access. The login job is app.personalflow.family.local. Without a paired phone or active invitation it uses only a permission-restricted local control socket. During service, port 48453 accepts authenticated requests from the local private network. Do not forward it to the internet.

The owner Mac needs Node 22 or newer, Python 3 with cryptography, an Apple Development signing identity and its existing Personal Flow Keychain configuration. The install script runs on that Mac only. Pairing codes are drawn with Core Image. A separate Keychain item stores the TLS identity and the paired token digest. A successful replacement pairing invalidates the previous phone. TLS identity changes require pairing again. Restart the family login service after changing provider credentials.

The relay accepts only the supported speech and writing operations. It reconstructs outbound requests against fixed provider URLs, never sends provider secrets to the phone and does not persist audio or text. Keep the Mac awake and signed in. Network isolation, a changed local hostname, expired certificate or firewall rules may interrupt access. Users of the service trust the Mac operator with the in-flight speech and writing data.

## Testing

Run the Swift verifier in the private cloud environment. In family/mac run npm ci with lifecycle scripts disabled and run node --test test.mjs for the mock WebSocket, HTTPS, pairing, provider routing and revocation checks. The local Apple client test uses synthetic traffic. In family/iphone run python3 test_renewal.py to verify the service refuses ambiguous phones, other builds and the owner's phone. No test uses a billable speech request.

## iPhone

See the family setup guide. The source archive omits the owner tools and test fixtures. The optional renewal launcher runs in the signing person's macOS login only after initial installation. It uses a separate status directory, bundle identifiers, Keychain group and launch job.
