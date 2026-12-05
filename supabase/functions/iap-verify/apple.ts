import { Buffer } from "node:buffer";
import { APPLE_ROOT_CA_G3_BASE64 } from "./apple_root.ts";
import type { AppleEnvironment, Config, Transaction } from "./handler.ts";


function b64url(data: Uint8Array | string): string {
  const bytes = typeof data === "string"
    ? new TextEncoder().encode(data)
    : data;
  let bin = "";
  for (const byte of bytes) bin += String.fromCharCode(byte);
  return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

// Signs the App Store Server API token with WebCrypto: the Node-compat
// jsonwebtoken path used by Apple's client fails on the edge runtime.
export async function signAppleJwt(config: Config): Promise<string> {
  const der = Uint8Array.from(
    atob(config.privateKey.replace(/-----[A-Z ]+-----|\s/g, "")),
    (c) => c.charCodeAt(0),
  );
  const key = await crypto.subtle.importKey(
    "pkcs8",
    der,
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const now = Math.floor(Date.now() / 1000);
  const input = `${
    b64url(JSON.stringify({ alg: "ES256", kid: config.keyId, typ: "JWT" }))
  }.${
    b64url(JSON.stringify({
      iss: config.issuerId,
      iat: now,
      exp: now + 300,
      aud: "appstoreconnect-v1",
      bid: config.bundleId,
    }))
  }`;
  const signature = new Uint8Array(
    await crypto.subtle.sign(
      { name: "ECDSA", hash: "SHA-256" },
      key,
      new TextEncoder().encode(input),
    ),
  );
  return `${input}.${b64url(signature)}`;
}

function fromB64(text: string, url = false): Uint8Array {
  let b = text;
  if (url) {
    b = b.replace(/-/g, "+").replace(/_/g, "/");
    while (b.length % 4) b += "=";
  }
  return Uint8Array.from(atob(b), (c) => c.charCodeAt(0));
}

function contains(haystack: Uint8Array, needle: number[]): boolean {
  outer: for (let i = 0; i <= haystack.length - needle.length; i++) {
    for (let j = 0; j < needle.length; j++) {
      if (haystack[i + j] !== needle[j]) continue outer;
    }
    return true;
  }
  return false;
}

// Apple marker OIDs: 1.2.840.113635.100.6.2.1 (WWDR intermediate) and
// 1.2.840.113635.100.6.11.1 (receipt-signing leaf).
const OID_PREFIX = [0x06, 0x0a, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x63, 0x64, 0x06];

function sameBytes(a: Uint8Array, b: Uint8Array): boolean {
  return a.length === b.length && a.every((v, i) => v === b[i]);
}

interface Tlv {
  tag: number;
  start: number;
  body: number;
  end: number;
}

function tlv(buf: Uint8Array, at: number): Tlv {
  const tag = buf[at];
  let len = buf[at + 1];
  let body = at + 2;
  if (len & 0x80) {
    const n = len & 0x7f;
    len = 0;
    for (let i = 0; i < n; i++) len = len * 256 + buf[at + 2 + i];
    body = at + 2 + n;
  }
  if (body + len > buf.length) throw new Error("bad der");
  return { tag, start: at, body, end: body + len };
}

interface ParsedCert {
  tbs: Uint8Array;
  spki: Uint8Array;
  sigAlgOid: string;
  signature: Uint8Array;
  notBefore: number;
  notAfter: number;
}

function parseTime(buf: Uint8Array, t: Tlv): number {
  const text = new TextDecoder().decode(buf.subarray(t.body, t.end));
  const m = t.tag === 0x17
    ? /^(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)Z$/.exec(text)
    : /^(\d{4})(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)Z$/.exec(text);
  if (!m) throw new Error("bad time");
  let year = Number(m[1]);
  if (t.tag === 0x17) year += year >= 50 ? 1900 : 2000;
  return Date.UTC(year, Number(m[2]) - 1, Number(m[3]), Number(m[4]), Number(m[5]), Number(m[6]));
}

function hex(buf: Uint8Array): string {
  return [...buf].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function parseCert(der: Uint8Array): ParsedCert {
  const cert = tlv(der, 0);
  const tbs = tlv(der, cert.body);
  const alg = tlv(der, tbs.end);
  const sig = tlv(der, alg.end);
  const algOid = tlv(der, alg.body);
  let at = tbs.body;
  let field = tlv(der, at);
  if (field.tag === 0xa0) field = tlv(der, (at = field.end)); // serial
  else throw new Error("unexpected version");
  at = field.end; // after serial
  const innerAlg = tlv(der, at);
  const issuer = tlv(der, innerAlg.end);
  const validity = tlv(der, issuer.end);
  const subject = tlv(der, validity.end);
  const spki = tlv(der, subject.end);
  const nb = tlv(der, validity.body);
  const na = tlv(der, nb.end);
  return {
    tbs: der.subarray(tbs.start, tbs.end),
    spki: der.subarray(spki.start, spki.end),
    sigAlgOid: hex(der.subarray(algOid.body, algOid.end)),
    // BIT STRING: first body byte is the unused-bit count
    signature: der.subarray(sig.body + 1, sig.end),
    notBefore: parseTime(der, nb),
    notAfter: parseTime(der, na),
  };
}

function derSigToRaw(der: Uint8Array, size: number): Uint8Array {
  const seq = tlv(der, 0);
  const r = tlv(der, seq.body);
  const s = tlv(der, r.end);
  const out = new Uint8Array(size * 2);
  for (const [t, off] of [[r, 0], [s, size]] as const) {
    let v = der.subarray(t.body, t.end);
    while (v.length > size && v[0] === 0) v = v.subarray(1);
    if (v.length > size) throw new Error("bad signature integer");
    out.set(v, off + size - v.length);
  }
  return out;
}

/** True when `child` is signed by the key in `issuerSpki`. */
async function signedBy(
  child: ParsedCert,
  issuerSpki: Uint8Array,
): Promise<boolean> {
  const p384 = issuerSpki.length > 100;
  const curve = p384 ? "P-384" : "P-256";
  const hash = child.sigAlgOid === "2a8648ce3d040303"
    ? "SHA-384"
    : child.sigAlgOid === "2a8648ce3d040302"
    ? "SHA-256"
    : null;
  if (!hash) throw new Error("unsupported certificate signature");
  const key = await crypto.subtle.importKey(
    "spki",
    issuerSpki,
    { name: "ECDSA", namedCurve: curve },
    false,
    ["verify"],
  );
  return crypto.subtle.verify(
    { name: "ECDSA", hash },
    key,
    derSigToRaw(child.signature, p384 ? 48 : 32),
    child.tbs,
  );
}

/** Verifies Apple's signed JWS (x5c chain to the embedded root + ES256). */
export async function verifyAppleJws(
  signed: string,
  root: Uint8Array,
  expect: {
    environment: AppleEnvironment;
    bundleId: string;
    appId: number;
  },
): Promise<Transaction> {
  const parts = signed.split(".");
  if (parts.length !== 3) throw new Error("malformed jws");
  const dec = new TextDecoder();
  const header = JSON.parse(dec.decode(fromB64(parts[0], true)));
  if (header.alg !== "ES256" || !Array.isArray(header.x5c)) {
    throw new Error("unsupported jws header");
  }
  if (header.x5c.length !== 3) throw new Error("unexpected chain length");
  const raws = header.x5c.map((c: string) => fromB64(c));
  const chain = raws.map((r: Uint8Array) => parseCert(r));
  const rootCert = parseCert(root);
  const now = Date.now();
  for (const cert of chain) {
    if (now < cert.notBefore || now > cert.notAfter) {
      throw new Error("certificate not valid now");
    }
  }
  if (!contains(raws[0], [...OID_PREFIX, 0x0b, 0x01])) {
    throw new Error("leaf marker missing");
  }
  if (!contains(raws[1], [...OID_PREFIX, 0x02, 0x01])) {
    throw new Error("intermediate marker missing");
  }
  if (!await signedBy(chain[0], chain[1].spki)) throw new Error("bad leaf");
  if (!await signedBy(chain[1], chain[2].spki)) {
    throw new Error("bad intermediate");
  }
  if (!sameBytes(raws[2], root) && !await signedBy(chain[2], rootCert.spki)) {
    throw new Error("untrusted root");
  }
  const key = await crypto.subtle.importKey(
    "spki",
    chain[0].spki,
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["verify"],
  );
  const ok = await crypto.subtle.verify(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    fromB64(parts[2], true),
    new TextEncoder().encode(`${parts[0]}.${parts[1]}`),
  );
  if (!ok) throw new Error("bad signature");
  const payload = JSON.parse(dec.decode(fromB64(parts[1], true)));
  if (payload.bundleId !== expect.bundleId) throw new Error("bundle mismatch");
  if (payload.environment !== expect.environment) {
    throw new Error("environment mismatch");
  }
  if (
    expect.environment === "Production" && payload.appAppleId !== undefined &&
    Number(payload.appAppleId) !== expect.appId
  ) throw new Error("app id mismatch");
  return payload as Transaction;
}

export function createAppleServices(config: Config) {
  const root = Buffer.from(APPLE_ROOT_CA_G3_BASE64, "base64");
  return {
    async lookup(
      transactionId: string,
      environment: AppleEnvironment,
    ): Promise<string | null> {
      const host = environment === "Production"
        ? "https://api.storekit.itunes.apple.com"
        : "https://api.storekit-sandbox.itunes.apple.com";
      const token = await signAppleJwt(config);
      const response = await fetch(
        `${host}/inApps/v1/transactions/${encodeURIComponent(transactionId)}`,
        { headers: { Authorization: `Bearer ${token}` } },
      );
      if (!response.ok) {
        let apiError: number | undefined;
        try {
          apiError = (await response.json())?.errorCode;
        } catch { /* body is optional */ }
        if (response.status === 404 && apiError === 4040010) return null;
        console.error(
          "IAP Apple lookup diagnostic",
          environment,
          `http=${response.status} api=${apiError}`,
        );
        throw new Error(`Apple lookup failed: ${response.status}`);
      }
      const body = await response.json();
      if (
        typeof body?.signedTransactionInfo !== "string" ||
        !body.signedTransactionInfo
      ) {
        throw new Error("Missing signed transaction");
      }
      return body.signedTransactionInfo;
    },
    verify(
      signed: string,
      environment: AppleEnvironment,
    ): Promise<Transaction> {
      return verifyAppleJws(signed, root, {
        environment,
        bundleId: config.bundleId,
        appId: config.appId,
      });
    },
  };
}
