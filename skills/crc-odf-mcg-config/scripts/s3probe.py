#!/usr/bin/env python3
"""s3probe.py — S3 PUT/GET/LIST/DELETE round trip with stdlib-only SigV4.

Reads the ObjectBucketClaim ConfigMap/Secret env vars (BUCKET_HOST,
BUCKET_PORT, BUCKET_NAME, AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY) and
trusts the in-cluster service CA. Prints PUT_OK/GET_OK/LIST_OK/DELETE_OK.
"""
import datetime, hashlib, hmac, os, ssl, sys, urllib.parse, urllib.request

HOST, PORT = os.environ["BUCKET_HOST"], os.environ.get("BUCKET_PORT", "443")
BUCKET = os.environ["BUCKET_NAME"]
AK, SK = os.environ["AWS_ACCESS_KEY_ID"], os.environ["AWS_SECRET_ACCESS_KEY"]
REGION = os.environ.get("BUCKET_REGION") or "us-east-1"
CA = "/var/run/secrets/kubernetes.io/serviceaccount/service-ca.crt"
CTX = ssl.create_default_context(cafile=CA)
HOSTPORT = HOST if PORT in ("", "443") else f"{HOST}:{PORT}"


def call(method, key="", query="", body=b""):
    now = datetime.datetime.now(datetime.timezone.utc)
    amz, day = now.strftime("%Y%m%dT%H%M%SZ"), now.strftime("%Y%m%d")
    path = "/" + BUCKET + ("/" + urllib.parse.quote(key) if key else "")
    payload = hashlib.sha256(body).hexdigest()
    hdrs = {"host": HOSTPORT, "x-amz-content-sha256": payload, "x-amz-date": amz}
    signed = ";".join(sorted(hdrs))
    canon = "".join(f"{k}:{hdrs[k]}\n" for k in sorted(hdrs))
    creq = "\n".join([method, path, query, canon, signed, payload])
    scope = f"{day}/{REGION}/s3/aws4_request"
    sts = "\n".join(["AWS4-HMAC-SHA256", amz, scope, hashlib.sha256(creq.encode()).hexdigest()])
    k = ("AWS4" + SK).encode()
    for part in (day, REGION, "s3", "aws4_request"):
        k = hmac.new(k, part.encode(), hashlib.sha256).digest()
    sig = hmac.new(k, sts.encode(), hashlib.sha256).hexdigest()
    hdrs["Authorization"] = f"AWS4-HMAC-SHA256 Credential={AK}/{scope}, SignedHeaders={signed}, Signature={sig}"
    url = f"https://{HOSTPORT}{path}" + (f"?{query}" if query else "")
    req = urllib.request.Request(url, data=body if method == "PUT" else None, method=method, headers=hdrs)
    with urllib.request.urlopen(req, context=CTX, timeout=30) as resp:
        return resp.status, resp.read()


def main():
    data = b"hello-mcg"
    try:
        call("PUT", "probe.txt", body=data); print("PUT_OK")
        _, got = call("GET", "probe.txt"); print("GET_OK" if got == data else f"GET_MISMATCH {got!r}")
        _, lst = call("GET", query="list-type=2"); print("LIST_OK" if b"probe.txt" in lst else "LIST_MISSING")
        call("DELETE", "probe.txt"); print("DELETE_OK")
    except urllib.error.HTTPError as e:
        print(f"HTTP {e.code}: {e.read()[:300]!r}"); sys.exit(1)


if __name__ == "__main__":
    main()
