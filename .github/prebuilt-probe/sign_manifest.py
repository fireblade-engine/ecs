# Usage: python3 -I sign_manifest.py <zip> <out.json> <leaf.key> <leaf.cer> <root.cer> <products-csv> <include-csv>
# Writes a SwiftPM prebuilts manifest signed in SwiftPM's JWS format (RS256, x5c chain leaf..root).
import base64, hashlib, json, subprocess, sys

zip_path, out, key, leaf, root, products, includes = sys.argv[1:8]
checksum = hashlib.sha256(open(zip_path, "rb").read()).hexdigest()
manifest = {"libraries": [{
    "checksum": checksum,
    "includePath": includes.split(","),
    "name": "MacroSupport",
    "products": products.split(","),
}]}

def swiftpm_json(obj):
    # Matches JSONEncoder.makeWithDefaults(): prettyPrinted + sortedKeys + withoutEscapingSlashes.
    return json.dumps(obj, indent=2, sort_keys=True, separators=(",", " : "), ensure_ascii=False).encode()

b64u = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=")
chain = [base64.b64encode(open(p, "rb").read()).decode() for p in (leaf, root)]
signing_input = b64u(swiftpm_json({"alg": "RS256", "x5c": chain})) + b"." + b64u(swiftpm_json(manifest))
sig = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key], input=signing_input,
                     capture_output=True, check=True).stdout
name = {"commonName": "Local Prebuilts Signer", "organization": "Local", "organizationalUnit": "LOCAL", "userID": "LOCAL"}
signed = {"manifest": manifest, "signature": {
    "signature": (signing_input + b"." + b64u(sig)).decode(),
    "certificate": {"subject": name, "issuer": {"commonName": "Local Prebuilts Root", "organization": "Local"}},
}}
open(out, "wb").write(swiftpm_json(signed))
print(checksum)
