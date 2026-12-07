#!/usr/bin/env python3
"""Make a new salt + hash for the app lock.

Run:  python3 tools/make_lock_hash.py
Then paste the three printed values into _salt, _rounds and _expectedHash
in lib/app_lock.dart. The password itself is never saved anywhere.
"""
import getpass, hashlib, secrets

pw = getpass.getpass("New password: ")
if pw != getpass.getpass("Repeat password: "):
    raise SystemExit("Passwords do not match.")
if len(pw) < 6:
    raise SystemExit("Use at least 6 characters.")

salt = secrets.token_hex(16)
rounds = 20000
b = (salt + ":" + pw).encode()
sb = salt.encode()
for _ in range(rounds):
    b = hashlib.sha256(b + sb).digest()

print("\nPaste into lib/app_lock.dart:\n")
print(f"const String _salt = '{salt}';")
print(f"const int _rounds = {rounds};")
print(f"const String _expectedHash =\n    '{b.hex()}';")
