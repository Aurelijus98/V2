#!/usr/bin/env python3
"""Mints a fake Google id_token signed by out/signing.key (LOCAL tests only).
Usage: mint.py EMAIL NONCE [SUB]   (audience = $GOOGLE_CLIENT_ID)"""
import base64, hashlib, json, os, pathlib, sys, time
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding

email, nonce = sys.argv[1], sys.argv[2]
sub = sys.argv[3] if len(sys.argv) > 3 else hashlib.sha1(email.encode()).hexdigest()[:20]
key = serialization.load_pem_private_key(
    (pathlib.Path(__file__).parent / "out/signing.key").read_bytes(), password=None)
enc = lambda d: base64.urlsafe_b64encode(json.dumps(d, separators=(",", ":")).encode()).rstrip(b"=")
now = int(time.time())
claims = {"iss": "https://accounts.google.com", "aud": os.environ["GOOGLE_CLIENT_ID"],
          "azp": os.environ["GOOGLE_CLIENT_ID"], "sub": sub, "email": email, "email_verified": True,
          "name": "Test User", "picture": "https://example.com/a.png", "nonce": nonce,
          "iat": now, "exp": now + 600}
signing_input = enc({"alg": "RS256", "kid": "mock-1", "typ": "JWT"}) + b"." + enc(claims)
sig = key.sign(signing_input, padding.PKCS1v15(), hashes.SHA256())
print((signing_input + b"." + base64.urlsafe_b64encode(sig).rstrip(b"=")).decode())
