#!/usr/bin/env python3
"""Generates a throw-away fake Google for LOCAL tests only (never deploy):
- a CA + TLS cert for www.googleapis.com (Kratos trusts it via SSL_CERT_FILE),
- an RSA signing key and its JWKS at out/www/oauth2/v3/certs.
Everything lands in out/ (git-ignored)."""
import base64, datetime, json, pathlib
from cryptography import x509
from cryptography.x509.oid import NameOID
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa

OUT = pathlib.Path(__file__).parent / "out"
(OUT / "www/oauth2/v3").mkdir(parents=True, exist_ok=True)
now = datetime.datetime.now(datetime.timezone.utc)
pem = lambda k: k.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption())

ca_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
ca_name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "VeroMaps local test CA")])
ca = (x509.CertificateBuilder().subject_name(ca_name).issuer_name(ca_name)
      .public_key(ca_key.public_key()).serial_number(x509.random_serial_number())
      .not_valid_before(now - datetime.timedelta(days=1)).not_valid_after(now + datetime.timedelta(days=30))
      .add_extension(x509.BasicConstraints(ca=True, path_length=None), critical=True)
      .sign(ca_key, hashes.SHA256()))

tls_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
tls = (x509.CertificateBuilder()
       .subject_name(x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "www.googleapis.com")]))
       .issuer_name(ca_name).public_key(tls_key.public_key()).serial_number(x509.random_serial_number())
       .not_valid_before(now - datetime.timedelta(days=1)).not_valid_after(now + datetime.timedelta(days=30))
       .add_extension(x509.SubjectAlternativeName([x509.DNSName("www.googleapis.com")]), critical=False)
       .sign(ca_key, hashes.SHA256()))

(OUT / "tls.key").write_bytes(pem(tls_key))
(OUT / "tls.crt").write_bytes(tls.public_bytes(serialization.Encoding.PEM))
(OUT / "bundle.pem").write_bytes(ca.public_bytes(serialization.Encoding.PEM))

sign_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
(OUT / "signing.key").write_bytes(pem(sign_key))
n = sign_key.public_key().public_numbers()
b64 = lambda i: base64.urlsafe_b64encode(i.to_bytes((i.bit_length() + 7) // 8, "big")).rstrip(b"=").decode()
jwks = {"keys": [{"kty": "RSA", "alg": "RS256", "use": "sig", "kid": "mock-1", "n": b64(n.n), "e": b64(n.e)}]}
(OUT / "www/oauth2/v3/certs").write_text(json.dumps(jwks))
for f in OUT.rglob("*"):
    f.chmod(0o755 if f.is_dir() else 0o644)
print("google-mock generated in", OUT)
