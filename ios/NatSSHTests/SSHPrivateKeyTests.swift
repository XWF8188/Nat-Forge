import XCTest
import CryptoKit
import NIOSSH
@testable import NatSSH

/// 私钥登录测试。夹具是一次性生成的测试钥匙（口令 testpass123，bcrypt 轮数 1），
/// 不是任何真实服务器凭据。
final class SSHPrivateKeyTests: XCTestCase {
    static let ed25519Plain = """
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACC1UpENKt81bAmSPubim1dn7CbIhJcz0kG5WVgk62MJRgAAAJBrT714a0+9
eAAAAAtzc2gtZWQyNTUxOQAAACC1UpENKt81bAmSPubim1dn7CbIhJcz0kG5WVgk62MJRg
AAAEDtjG7ddlnXcoCKvQoTuPlApf6iXb916kDguUFdc4kx1rVSkQ0q3zVsCZI+5uKbV2fs
JsiElzPSQblZWCTrYwlGAAAADGFyZ29zc2gtdGVzdAE=
-----END OPENSSH PRIVATE KEY-----
"""
    static let ed25519Enc = """
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAACmFlczI1Ni1jdHIAAAAGYmNyeXB0AAAAGAAAABAeO778uK
CAJPTG3Q7d3BMgAAAAAQAAAAEAAAAzAAAAC3NzaC1lZDI1NTE5AAAAIDFcpdyPQdVlatpc
qSBBoASdoFrG2VLNBPs34jgfA8d4AAAAkHGBdORcTDTTQhkMCqLeeF8mCI3ke2hTgZCPvg
4mgS2YnscliyZAa7Bi2Yuqy2wHRDcXEsdfsz0n39mWP18Kw0Wnl+qbgpFgvV4+7ETyZKD3
XR7eBK8ZrB88DdNzTWIXnCCvXWXbcfBIfMApslFaogvygyZhQTwx04vIWr+DgDIesfX4Ab
TA9F5UtQtgYSc99w==
-----END OPENSSH PRIVATE KEY-----
"""
    static let ecdsa256Plain = """
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAaAAAABNlY2RzYS
1zaGEyLW5pc3RwMjU2AAAACG5pc3RwMjU2AAAAQQTTF1Wo+1bXz1UbYsQGTcAbw5u7jg+k
2J50w1vcQ1gl+bBHwe+4ujv4Itpi4o5YwPMnW5eTZJNB583JA/tc1RZMAAAAqAN2FY8Ddh
WPAAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBNMXVaj7VtfPVRti
xAZNwBvDm7uOD6TYnnTDW9xDWCX5sEfB77i6O/gi2mLijljA8ydbl5Nkk0HnzckD+1zVFk
wAAAAhAJkrvZehua4PFcr1olNVrbGb9fEw1AU8kfogfIEghSdbAAAADGFyZ29zc2gtdGVz
dAECAw==
-----END OPENSSH PRIVATE KEY-----
"""
    static let ecdsa256Enc = """
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAACmFlczI1Ni1jdHIAAAAGYmNyeXB0AAAAGAAAABBER8pE0k
MJg7U6bRf7bb9DAAAAAQAAAAEAAABoAAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlz
dHAyNTYAAABBBD79IPigp7cUW2Lh5jTxhufR8tAoOsnYgHNkXxrWdQ75Nn0nr1v7roFYB0
Dj/iQxc398dFKhh7gNc3ian5qy70cAAACwez2WWKk8sQgxmMJiGQ0D9FF8CnUOno8+y382
leumxA+99MzDiQI/HldX/NJ0cMVTFl6xnI6aQwxwkAvur1c3eV5iFhq/mmE1MTGHMpbaUh
z2Nq3QRQ7yLpczJWkKVXF9IXuTYgzeJDXR3p7rj0lJi2/IyeLPRnkLvkWMfQra1g9NQmR3
HgOgeTJmPpF53omuUSLC9Uli73QDRuPTcuy/avHVwerDZ6/1ryRkzY/Lzl8=
-----END OPENSSH PRIVATE KEY-----
"""
    static let ecdsa384Plain = """
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAiAAAABNlY2RzYS
1zaGEyLW5pc3RwMzg0AAAACG5pc3RwMzg0AAAAYQQYsAWa7WDeaiMqVnNfZWP04ZaQwJbo
G9Va6ji+oyu+lYISfdFTdk0wwyS2uNqKKnzSoQmHmuNlV2nn2SNAVy5Fx+iZt4ddgPMyHu
2p1OhgTxqpBfVEQ2SkBJsWbBGNJ1kAAADYvV/gSb1f4EkAAAATZWNkc2Etc2hhMi1uaXN0
cDM4NAAAAAhuaXN0cDM4NAAAAGEEGLAFmu1g3mojKlZzX2Vj9OGWkMCW6BvVWuo4vqMrvp
WCEn3RU3ZNMMMktrjaiip80qEJh5rjZVdp59kjQFcuRcfombeHXYDzMh7tqdToYE8aqQX1
RENkpASbFmwRjSdZAAAAMA2a/O1BsBfNdw7NNblGSXAfe6pq97j36fBHnCH6VCMUi2WVPa
W1tdN84RLshJ5HWwAAAAxhcmdvc3NoLXRlc3QBAgME
-----END OPENSSH PRIVATE KEY-----
"""
    static let ecdsa384Enc = """
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAACmFlczI1Ni1jdHIAAAAGYmNyeXB0AAAAGAAAABDcNTz+4q
H8PuLse89wSZiwAAAAAQAAAAEAAACIAAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlz
dHAzODQAAABhBNmpiSe54Kh1uV6KoiPRBXkNgPg2Wk/nPfGeuHsA6+isS5eSnevokgGhzg
LB5QTzTd7NUonxPX/0UtXE0WTieymAoXOjT1XfeILJgPVWAVynCiEOOXnaLKWfrrMXbmYM
tQAAAOCS6kMKaTphqGgsZkUYDqq/kUJWnrRNMM4V0CZjV45dh0CywXDBciprFC79l0Bt+B
qKnlbTZIvjddkwoG5BpCV/w9whmUlfoacks7gZz19UtJcDh//i6R9GbMTDFXbWjibSnVVd
aR8qCGnzEoVQJRjah5IYuVYIo6JTC8g7utZANpBSx97Jo3J0NVMRdDSrWy0q0ffk7RIRdA
5+aB1FMj0nAUvHsShBBfDDixJ7a2v7+JHAKpZuOASHyl++08YxT9I4KfZVt0MwOk3HuJbb
TTS8AkGVZs7T9zUbLeAOBeDerg==
-----END OPENSSH PRIVATE KEY-----
"""
    static let ecdsa521Plain = """
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAArAAAABNlY2RzYS
1zaGEyLW5pc3RwNTIxAAAACG5pc3RwNTIxAAAAhQQBvU4/QAi9R3aYgIVHtl2QBcRQT6Ty
KkZAfWobW9oqeO9y2I20KRVPGBRk6uRwND9FMHzrQb7m3FGCh0VDzH7zpMYBLLRpOJIcfO
bRdnLHk5E+brn1Iec13wluDOhNpYC2nsdvRR8s0hK2tCfpCfX26xZKdc9HIAYZ+GGZv/+H
M4PuEs4AAAEQOwQa9jsEGvYAAAATZWNkc2Etc2hhMi1uaXN0cDUyMQAAAAhuaXN0cDUyMQ
AAAIUEAb1OP0AIvUd2mICFR7ZdkAXEUE+k8ipGQH1qG1vaKnjvctiNtCkVTxgUZOrkcDQ/
RTB860G+5txRgodFQ8x+86TGASy0aTiSHHzm0XZyx5ORPm659SHnNd8JbgzoTaWAtp7Hb0
UfLNIStrQn6Qn19usWSnXPRyAGGfhhmb//hzOD7hLOAAAAQgGp3jloer+jVqqLqjx36Qfy
ki780c3zxGHcL1S9mAUKQak+Brd4/x5TWkWb6noM3Tsx/Bfqp2cMbGPvKvUqc/caNQAAAA
xhcmdvc3NoLXRlc3QBAgMEBQY=
-----END OPENSSH PRIVATE KEY-----
"""
    static let ecdsa521Enc = """
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAACmFlczI1Ni1jdHIAAAAGYmNyeXB0AAAAGAAAABBcUyWW/B
vCVZ5JQwffbsbSAAAAAQAAAAEAAACsAAAAE2VjZHNhLXNoYTItbmlzdHA1MjEAAAAIbmlz
dHA1MjEAAACFBAEHQjbuOrMx1dU/Sjo+wsHzkdYNdr7Clxs6Md7QNwmhZd3GQnO48hDYid
QRR/jlu8wHmZp7Xc6+NkU0orXt1MuFSAFXc2B9Nj9mbkfRyg/BN3kW4XZe/VIj28x38oGP
Ro1pTSIurrLVy+ChG1kaF/LADd/JgqIuFjw/6gc/tFPkBy5lGwAAARBIQAC/PnAPVDxjhN
OIAqcrZEEvwKbgo0Zp2vcrXYU6EOajgfvE2LQeUDAPHg/1X5yA4DQEUxWeH4ToMMHVBx+n
FZw8AqTK5qZQmfmmOxAOVE6l9XEA2QRJgDVAbY+0+923+aAliFE/VPZ61hwjh2pNdnVLYa
DOc30GeqOxqbyQCYTQRAc8/JmdhNYn6ddd7PcOsy8k7256QROglJUxIPm6dWMf6dC8rPMv
RdHZSV5U97bbSwynUChxxmv1GlTOV5FsDrscMsDepILIAgaboGM6cleVqkQUxoPdI5fmSC
lzw51V2dnPO4sAU0alWsk7PTWLf7WPMUqc3j9xnYW/Z9Gi0egluLRVSA3NvGdrTS73gQ==
-----END OPENSSH PRIVATE KEY-----
"""
    static let rsaPlain = """
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAABFwAAAAdzc2gtcn
NhAAAAAwEAAQAAAQEAzwNHELEVlqG0Cd60TE/bGyDx5F/XRZNhifoGFDBeQipl7cRCqVUm
FjqECm0RTRyPeq5huhQ5cKsJLyrR2b6moilXUkcJKfz7jHntnkgb1/v6KEgvzA5J+JAkod
NE6R1awzd0vzQZeNwPJeRfN8yqhZ/oT8zsqzkfMplHoGpaVpta9KScU84Jtr9MaE85KfrO
5fU3HdH4M7NeVvJp9FHEhSR1SXMpuapmr/i0GUdjj/H6I5c9b6KQ0GL6UrSVPezNRxJmAz
ewFjhzdtojh0SVFu8hRWgD9BGBbaCRId0NL6S267zNoORE5AIILVUNoOFw5ghIDwLEmmbc
LLd8cCRICwAAA8hONVKYTjVSmAAAAAdzc2gtcnNhAAABAQDPA0cQsRWWobQJ3rRMT9sbIP
HkX9dFk2GJ+gYUMF5CKmXtxEKpVSYWOoQKbRFNHI96rmG6FDlwqwkvKtHZvqaiKVdSRwkp
/PuMee2eSBvX+/ooSC/MDkn4kCSh00TpHVrDN3S/NBl43A8l5F83zKqFn+hPzOyrOR8ymU
egalpWm1r0pJxTzgm2v0xoTzkp+s7l9Tcd0fgzs15W8mn0UcSFJHVJcym5qmav+LQZR2OP
8fojlz1vopDQYvpStJU97M1HEmYDN7AWOHN22iOHRJUW7yFFaAP0EYFtoJEh3Q0vpLbrvM
2g5ETkAggtVQ2g4XDmCEgPAsSaZtwst3xwJEgLAAAAAwEAAQAAAQAC1xgsA0n5CZnsmBN1
h+jz1oALHUIuWwciZf2cXEzcGonQeSSy/w8+jH9QR055S4mFFOG+tFVUwDv9hi21OkI+BP
7aNaL2DQRZ2ThojLO5GGTGawsg1myvDjHlIylrC13kl3JbceMMP0oD6pNgiBx/fddUSkr6
+cB9qLsMro4zvvfvhVzCs4KhD3Cfg3RMeYBkPg1D38FO6y9ktY4kNmDRLSJbM/Fc3JlK1v
33QkimSGDgZPjhQRQGeIRUXhUlyuCaSnOou9TZaXC03GNbBHlRsFciU1E3EJ1j+wDsTIGC
JsZ0w3QgO3BD1d3oYFrvmR9poB3SmaCgX0gGXKGCzAA1AAAAgQCNk0Ho26wVWJA9AAV7YN
TD6VaGl1pJhmAavDV184m5gjQpQ16i1iSVDjivFPRFt/7/72i/9HF0y0h+4xwnVaeV3YOC
5wVEfzkwoey8BjHwyCDRZRE7R/pmglqNURMNW1n2mTUrx1uOZmVlN4LR8gNi2IY6WDugfa
MkrVHlSuWe1gAAAIEA5p7Q2XpDQUrz8cAW2YwTYBA7j+hZtr6Q8kKTcvtc/PcVEC3NHsMC
pv4HikE88WJT6qhqeteC+nQ0QT96ZJznUwjiEjIMTGSJsYPIVWnbhhD8KgezkLICFShlw4
pcNchUkDBpWpZiurz+un6mCuvD3aePv1c09E/Om0oap5QRp70AAACBAOXLX84HuuY/dINu
WuBrhSbgavoIVndD7eZL/6FLR1YhdTddJCZZ4xELTo46GV8twHb9YH+34Vi087PvkaNzCK
/Egg2JSIxisEoxA5pfUkf3SeZNF81CZLSnb8lIU8UjL+a1d7vTcbEUU7YyJNaXTKTTRRyP
6V2mJ5X43tM4LCdnAAAADGFyZ29zc2gtdGVzdAECAwQFBg==
-----END OPENSSH PRIVATE KEY-----
"""
    static let rsaEnc = """
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAACmFlczI1Ni1jdHIAAAAGYmNyeXB0AAAAGAAAABAzFSfP6Q
+IfuuZzChZulEQAAAAAQAAAAEAAAEXAAAAB3NzaC1yc2EAAAADAQABAAABAQDIq4yd7GYD
dBhVtnrpgxHBw8hvdlcuvALxKp92WEGU7JlTF0IngfPgiY03PuuaDxUt5G3SIl3Fm6/hTE
l6TewuTHO1GfszeY+9pvpVf2L70d3dY9zmqj4eWZpCRM0RgY8uOObxpykD2pJUCrs6dGqV
l+J4GXbHCz7aXexSMRv6v0SAEcZbIF3gFKVFdDWAd5wfAXuBx6M3lOQAFZeufFkclHp4YL
A6OXjUdyb8umbkM+vFUb1rBPS0DW+QvQkNSQvJszUYWm385eX9dynGdFx96Qg77Sg+ocRg
pAcLNwK0NmhEPX8RAKEZRdvr/Pia3hI0Epr455QYrKpv2L6tVmEVAAAD0AhWcK5YibiiVB
P2CZhtzQWuFlHnBaufKe44XAViroMqHK0a1t9zJ9chGbUqn5MwI260KaRc+Vl7b654ZNhV
Ohthr5a6z/0yqmrIWWz570tTzJXTiz6aeObX7IY98y4LCiqp7VBY5yx8PbtNZKODbyrPk2
/UKUq6NF3AzKryNOK5NhSWafqUmvo6UYjnmv8LeU0CW19qgON+q17jnC1WvNf0TB9Jjmv7
YUyFoWYVzrsd0S/o6MbBT35jOe7f8L3QI33pwFnnY3gTr+GtP/F/j0LF7M9yfVUmnK+ito
1PlSP/SThveCzwVRnMPk3Uz/kYP3EnQTB8ogZo44mbDz+kY8GkrtRg2yYkpvusZAT0nGkx
SE/scgSM4Xr/X3o+BGsoqu8wNNuFgSQPJz1dAW8XoGrL0lUqKMZ7JJfT3Seov5KlAVRh2D
CukeVOEjWK8PqKIB0mo+G7iL3xxTCmOVHZSQeCkN3cqYz5rLiiJGsgpGPQbm4mDXFi32dH
JD6Pjk6kDJj6MHT0P9P7hRyVJg049Vp+6Ge++mY+8/7XjPwt5E8ed+eNPLMP3zh6GhQfmP
3GNOyd51AxiWtX5wMsnyvkqn3c4LlcWDs+SFBqdSLnN1O9Kkv8AcN8wZgUntAoBcc9Go70
gN7Ah+jYc0EQmNqXIZ0t+VdTowUBxEg25ZRhc62r0zPLHGwD038smfHyF4oNOz0RMx2fsL
Sr8tGgFqNA+0bexj+D2jsocpBWsWJrgED+fIadFZnZFLvJHla2PyqFgbAnxNLbE6eYYoVW
P57H2eH9GJlz0Dx5d5rvih0yZt11WG34HmyEg8PdNzT9PNsUCktVgfNqW24DVZ9oYBn5E5
MQYwakJQumX1uZk7pyefOfoao1m6QSyoes2N8weaWysdxr+kP2x+o4XISlWYua6eNSAe6g
96ZUXc3Noc6bQ2BQgbgzlupiiOff09lsbIoVMl88iE4Z6eYwm+oO+P6otGt1sb41IIGlwM
j071mxnV5C/hOlmZtvbu0+Wqsww6WTAnq35q2duMqaCEhDWxhX0efwP6Cljd0LJMZ0LInO
1oesuXZJ49pqaak+8ONG146XaGV/fD8cA8gevx3hhOt2um4qDZbEClJixCrfy6KZ6HAl9T
z843Vc0tahd3Vp96czdBVI56GruEo8conpxlw6vhqpBep9ijlPNN/hmwh0x3TFXSBtV+s/
geI40ZGqEcDtMppBrrBythiSBLa+FUWFvL3C4H/PQDSLbqI0T/M7ynTsi2yh6SrzDquecl
5ooLMbBr7XCYN9YjqnEcebCNeSvK4=
-----END OPENSSH PRIVATE KEY-----
"""

    func testParsePlainKeys() throws {
        XCTAssertEqual(try SSHPrivateKeyParser.inspect(privateKey: Self.ed25519Plain, passphrase: nil),
                       SSHPrivateKeyInfo(kind: "Ed25519", isEncrypted: false))
        XCTAssertEqual(try SSHPrivateKeyParser.inspect(privateKey: Self.ecdsa256Plain, passphrase: nil).kind,
                       "ECDSA nistp256")
        XCTAssertEqual(try SSHPrivateKeyParser.inspect(privateKey: Self.ecdsa384Plain, passphrase: nil).kind,
                       "ECDSA nistp384")
        XCTAssertEqual(try SSHPrivateKeyParser.inspect(privateKey: Self.ecdsa521Plain, passphrase: nil).kind,
                       "ECDSA nistp521")
        XCTAssertEqual(try SSHPrivateKeyParser.inspect(privateKey: Self.rsaPlain, passphrase: nil),
                       SSHPrivateKeyInfo(kind: "RSA", isEncrypted: false))
    }

    func testParseEncryptedKeys() throws {
        for key in [Self.ed25519Enc, Self.ecdsa256Enc, Self.ecdsa384Enc, Self.ecdsa521Enc, Self.rsaEnc] {
            let info = try SSHPrivateKeyParser.inspect(privateKey: key, passphrase: "testpass123")
            XCTAssertTrue(info.isEncrypted, info.kind)
        }
    }

    func testEncryptedKeyPassphraseErrors() {
        XCTAssertThrowsError(try SSHPrivateKeyParser.inspect(privateKey: Self.ed25519Enc, passphrase: nil)) {
            XCTAssertEqual($0 as? SSHPrivateKeyError, .passphraseRequired)
        }
        XCTAssertThrowsError(try SSHPrivateKeyParser.inspect(privateKey: Self.rsaEnc, passphrase: "wrong")) {
            XCTAssertEqual($0 as? SSHPrivateKeyError, .incorrectPassphraseOrCorrupt)
        }
    }

    func testRejectsPEMAndGarbage() {
        XCTAssertThrowsError(try SSHPrivateKeyParser.inspect(
            privateKey: "-----BEGIN RSA PRIVATE KEY-----\nAAAA\n-----END RSA PRIVATE KEY-----",
            passphrase: nil)) {
            XCTAssertEqual($0 as? SSHPrivateKeyError, .unsupportedPEM)
        }
        XCTAssertThrowsError(try SSHPrivateKeyParser.inspect(privateKey: "不是私钥", passphrase: nil)) {
            XCTAssertEqual($0 as? SSHPrivateKeyError, .invalidFormat)
        }
        XCTAssertThrowsError(try SSHPrivateKeyParser.inspect(privateKey: "  ", passphrase: nil)) {
            XCTAssertEqual($0 as? SSHPrivateKeyError, .empty)
        }
    }

    func testRSASHA256SignatureVerifies() throws {
        let parsed = try SSHPrivateKeyParser.parse(privateKey: Self.rsaPlain, passphrase: nil)
        let digest = SHA256.hash(data: Data("natssh-test".utf8))
        let signature = try parsed.nioKey.sign(digest: digest)
        XCTAssertTrue(parsed.nioKey.publicKey.isValidSignature(signature, for: digest))
        let other = SHA256.hash(data: Data("different".utf8))
        XCTAssertFalse(parsed.nioKey.publicKey.isValidSignature(signature, for: other))
    }

    func testCredentialOrder() {
        XCTAssertEqual(
            SSHAuthOrder.orderedKinds(priority: .privateKeyFirst, hasPassword: true, hasPrivateKey: true),
            [.privateKey, .password])
        XCTAssertEqual(
            SSHAuthOrder.orderedKinds(priority: .passwordFirst, hasPassword: true, hasPrivateKey: true),
            [.password, .privateKey])
        XCTAssertEqual(
            SSHAuthOrder.orderedKinds(priority: .privateKeyFirst, hasPassword: true, hasPrivateKey: false),
            [.password])
        XCTAssertEqual(
            SSHAuthOrder.orderedKinds(priority: .passwordFirst, hasPassword: false, hasPrivateKey: true),
            [.privateKey])
        XCTAssertTrue(
            SSHAuthOrder.orderedKinds(priority: .privateKeyFirst, hasPassword: false, hasPrivateKey: false).isEmpty)
    }

    func testServerProfileOldJSONAndNoSecretsEncoded() throws {
        let old = #"{"id":"00000000-0000-0000-0000-000000000001","name":"a","host":"h","port":22,"username":"root"}"#
        let decoded = try JSONDecoder().decode(ServerProfile.self, from: Data(old.utf8))
        XCTAssertEqual(decoded.authPriority, .privateKeyFirst)

        var profile = decoded
        profile.authPriority = .passwordFirst
        let encoded = String(decoding: try JSONEncoder().encode(profile), as: UTF8.self)
        XCTAssertTrue(encoded.contains("passwordFirst"))
        XCTAssertFalse(encoded.contains("\"password\""))
        XCTAssertFalse(encoded.contains("\"privateKey\""))
        XCTAssertFalse(encoded.contains("passphrase"))
    }

    func testCallMuseBuiltInSkill() {
        let skill = AISkill.callMuse
        XCTAssertTrue(skill.isBuiltIn)
        XCTAssertTrue(skill.isEnabled)
        XCTAssertTrue(AISkill.isValidName(skill.name))
        // 描述随界面语言（8 语），只断言各语言都有的 Muse 字样与工具名
        XCTAssertTrue(skill.description.contains("Muse"))
        XCTAssertTrue(skill.description.contains("send_task_to_muse"))
        XCTAssertTrue(skill.description.contains("check_task_result"))
        XCTAssertTrue(skill.instructions.contains("send_task_to_muse"))
        XCTAssertTrue(skill.instructions.contains("check_task_result"))
        // builtIns/callMuse 是 computed var，每次访问新建实例（id 为新 UUID），
        // 不能用 Equatable contains 比整值，按名称+内置标记认
        XCTAssertTrue(AISkill.builtIns.contains { $0.name == skill.name && $0.isBuiltIn })
    }
}
