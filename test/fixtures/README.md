# Portal RSA test fixtures

Test-only RSA key pair for the portal login tests.

> **These keys are test fixtures. They have no relation to the real portal and
> must never be used outside the test suite.**

| File | Format | Size |
|---|---|---|
| `portal_rsa_test_private.pem` | PKCS#1 (`BEGIN RSA PRIVATE KEY`) | 2048-bit |
| `portal_rsa_test_public.pem` | SPKI (`BEGIN PUBLIC KEY`) | 2048-bit |

The portal publishes only a public key; no real private key exists in this
repository. The private fixture is checked in only so tests can decrypt the
login body and prove PKCS#1 v1.5 padding.

## Regenerate

```powershell
openssl genrsa -traditional -out test/fixtures/portal_rsa_test_private.pem 2048
openssl rsa -in test/fixtures/portal_rsa_test_private.pem -pubout -out test/fixtures/portal_rsa_test_public.pem
```

Generated with OpenSSL 3.5.4 on 2026-11-29. The private key is PKCS#1
(`-traditional`); the public key is SPKI, matching the portal's `publicKeytxt`.

کلید تست است؛ هیچ ارتباطی با پورتال ندارد.
