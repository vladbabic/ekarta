# SmartBox protocol as implemented by eKarta

The ePorezi site (`https://eporezi.purs.gov.rs`) signs tax forms with a smart card by talking to a small app on the
user's computer over a local WebSocket. This document describes the messages of that protocol, so that eKarta can do the
same job with the Serbian ID card on macOS. It is written for interoperability only.

eKarta is an independent project. It is not made, endorsed or supported by the Tax Administration (PURS).

Code: `App/SmartBox/`. Tests: `Tests/SmartBoxSessionTests.swift`, `Tests/XMLSignerTests.swift`.

---

## 1. Connection

| Item | Value |
|---|---|
| Transport | WebSocket, plain `ws://`, text frames with JSON |
| Address | loopback only: `127.0.0.1` and `::1` (browsers resolve `localhost` to either) |
| Port | the first free one of `17165`, `20806`, `65097`; the page tries them in turn |
| Origin | eKarta accepts only `https://eporezi.purs.gov.rs` and refuses every other page |
| Path, subprotocol | none |

The Origin check is eKarta's own rule. The messages carry the card PIN, and a card blocks after three wrong PINs, so no
other page may be allowed to reach this server.

Messages that are not a JSON object, or that name an unknown operation, get no reply.

---

## 2. Greeting (server to page, right after connect)

```json
{"operation":"ON_OPEN_EVENT","status":0,"payload":{"appName":"SmartBox","appVersion":"2.0.0","appBuild":1,"osName":"Mac OS X","osVersion":"15.5","osArch":"aarch64"}}
```

| field | value |
|---|---|
| `appName`, `appVersion`, `appBuild` | the protocol version eKarta implements: `"SmartBox"`, `"2.0.0"`, `1` |
| `osName` | `"Mac OS X"` |
| `osVersion` | macOS version, e.g. `"15.5"` or `"14.4.1"` |
| `osArch` | `"aarch64"` on Apple silicon, `"x86_64"` on Intel |

The greeting holds no secret and nothing from the card.

---

## 3. Envelope and status codes

Request:

```json
{"operation":"<OP>","input":{...}}
```

Success reply (keys in this order):

```json
{"operation":"<OP>","status":0,"payload":{...}}
```

Error reply (no `payload` key):

```json
{"operation":"GET_CERTIFICATES","status":1440}
```

`status` is a JSON integer.

| code | meaning |
|---|---|
| 0 | success |
| 1000 | unknown error |
| 1001 | malformed request |
| 1002 | required field missing |
| 1003 | `GET_INFO` was not called on this connection |
| 1004 | provider not available |
| 1005 | terminal (reader) not available |
| 1006 | certificate not available |
| 1100 | `GET_INFO` failed |
| 1200 | `GET_PROVIDERS` failed |
| 1300 | `GET_TERMINALS` failed |
| 1400 | `GET_CERTIFICATES` failed |
| 1440 | wrong PIN |
| 1441 | PIN blocked |
| 1500 | `GET_SIGNED_XML` failed |

Operations: `ON_OPEN_EVENT`, `GET_INFO`, `GET_PROVIDERS`, `GET_TERMINALS`, `GET_CERTIFICATES`, `GET_SIGNED_XML`.

### JSON format

The page forwards replies to the ePorezi server unchanged, so eKarta writes JSON by hand (`SmartBoxJSON`) to keep one
exact form: compact (no spaces), keys in the order shown in this document, absent values omitted rather than `null`,
the characters `< > & = '` escaped as `<` and so on, non-ASCII text as raw UTF-8.

---

## 4. Operations

A connection remembers the session id from `GET_INFO` and the provider, terminal and certificate chosen so far. Every
operation other than `GET_INFO` replies `1003` until `GET_INFO` has been called.

### 4.1 GET_INFO

| input key | type | required |
|---|---|---|
| `sbSession` | UUID string, issued by the ePorezi server | yes |
| `host` | string | yes (must be present; the value is not used) |
| `language` | string | no |

A missing or invalid field gives `1002`. A new `sbSession` clears the remembered choices.

```json
{"operation":"GET_INFO","status":0,"payload":{}}
```

The payload lists what was chosen earlier on this connection, in this order and only when set: `terminalId`,
`providerId`, `certificateId`. For example `{"terminalId":0,"providerId":3,"certificateId":"<alias>"}`.

The session id is only a key for this state. eKarta does not send it anywhere.

### 4.2 GET_PROVIDERS

Request: `{"operation":"GET_PROVIDERS"}`.

A provider is a certificate issuer. eKarta supports one, the Ministry of Interior (ID card), which has id `3`:

```json
{"operation":"GET_PROVIDERS","status":0,"payload":{"providers":[{"id":3,"name":"Ministarstvo unutrašnjih poslova CA"}]}}
```

### 4.3 GET_TERMINALS

Input: `providerId` (integer, required; missing gives `1002`, negative gives `1004`).

A terminal is a card reader with a card in it. eKarta reports at most one, with id `0` and the reader's name:

```json
{"operation":"GET_TERMINALS","status":0,"payload":{"terminals":[{"id":0,"name":"Alcor Micro AU9560"}]}}
```

With no supported card in a reader, or with a provider other than `3`, the list is empty.

### 4.4 GET_CERTIFICATES

Input: `pin` (string, required), `terminalId` (integer, required; negative gives `1005`).

eKarta verifies the PIN on the card and returns the card's qualified signing certificate (key usage nonRepudiation).
The authentication certificate is not offered here.

```json
{"operation":"GET_CERTIFICATES","status":0,"payload":{"certificates":[{"alias":"MUP-<FID>","name":"PETAR PETROVIĆ"}]}}
```

- `alias` is an opaque id; the page sends it back in `GET_SIGNED_XML`. eKarta uses `MUP-<FID>`, where FID is the
  certificate's file id on the card.
- `name` is the holder's given name and surname from the certificate subject.
- The reply holds no certificate bytes, no serial number and no JMBG.

Errors: `1440` for a wrong PIN (card answer `63Cx`), `1441` for a blocked PIN (`6983`), `1400` for anything else,
including no card. A PIN with a wrong format is refused before it reaches the card, so it does not use up a try.

### 4.5 GET_SIGNED_XML

| input key | type | missing gives |
|---|---|---|
| `certificate` | object `{"alias":string,"name":string}` | `1006` |
| `pin` | string | `1002` |
| `xml` | string: standard Base64 of the XML document (UTF-8) | `1002` |

eKarta verifies the PIN again, signs the document as described in section 5 and returns it:

```json
{"operation":"GET_SIGNED_XML","status":0,"payload":{"xml":"<Base64 of the signed document, without = padding>"}}
```

Any failure (wrong PIN, no card, invalid XML) gives `1500`.

---

## 5. XML signature

| Aspect | Value |
|---|---|
| Type | enveloped XMLDSig; `<Signature>` is the last child of the document element |
| Reference | one, `URI=""` (the whole document), no `Id` or `Type` |
| Transform | `http://www.w3.org/2000/09/xmldsig#enveloped-signature` |
| DigestMethod | `http://www.w3.org/2001/04/xmlenc#sha256` |
| CanonicalizationMethod | `http://www.w3.org/TR/2001/REC-xml-c14n-20010315` (inclusive C14N 1.0, without comments) |
| SignatureMethod | `http://www.w3.org/2001/04/xmldsig-more#rsa-sha256` (RSASSA-PKCS1-v1_5 with SHA-256) |
| KeyInfo | one `X509Data` with, in order: `X509Certificate` (signer only, no chain), `X509IssuerSerial`, `X509SubjectName` |
| X509IssuerName | RFC 2253 form: `CN=…,O=…,C=RS`, no spaces after commas |
| X509SerialNumber | decimal |
| X509SubjectName | `", "` separators and attribute names such as `SERIALNUMBER`, `GIVENNAME`, `SURNAME` |
| Output | the whole document as UTF-8, Base64 with the standard alphabet and without `=` padding |
| XML declaration | `<?xml version="1.0" encoding="UTF-8" standalone="no"?>` directly followed by the root element |

Signature element, with no whitespace between elements:

```xml
<Signature xmlns="http://www.w3.org/2000/09/xmldsig#"><SignedInfo><CanonicalizationMethod Algorithm="http://www.w3.org/TR/2001/REC-xml-c14n-20010315"/><SignatureMethod Algorithm="http://www.w3.org/2001/04/xmldsig-more#rsa-sha256"/><Reference URI=""><Transforms><Transform Algorithm="http://www.w3.org/2000/09/xmldsig#enveloped-signature"/></Transforms><DigestMethod Algorithm="http://www.w3.org/2001/04/xmlenc#sha256"/><DigestValue>BASE64(SHA256)</DigestValue></Reference></SignedInfo><SignatureValue>BASE64(RSA sig)</SignatureValue><KeyInfo><X509Data><X509Certificate>BASE64(DER)</X509Certificate><X509IssuerSerial><X509IssuerName>CN=…,O=…,C=RS</X509IssuerName><X509SerialNumber>123…</X509SerialNumber></X509IssuerSerial><X509SubjectName>CN=…, SERIALNUMBER=…, C=RS</X509SubjectName></X509Data></KeyInfo></Signature>
```

### How eKarta builds it (`XMLSigner`)

1. Decode `xml` from Base64 (padding optional) and parse it with libxml2, which ships with macOS.
2. `DigestValue` = Base64 of SHA-256 over the inclusive C14N 1.0 form of the document, taken before the signature is
   added. That equals the enveloped transform, because nothing else in the document changes.
3. Append `<Signature>` as the last child of the root, then canonicalize `SignedInfo` in document context
   (`xmlC14NExecute` with a visibility callback for the `SignedInfo` subtree). Inclusive C14N copies the namespace declarations in scope at the root onto
   `SignedInfo`; doing it in document context gets that right.
4. `SignatureValue`: SHA-256 of the canonical `SignedInfo`, wrapped in a PKCS#1 v1.5 block
   (`30 31 30 0d 06 09 60 86 48 01 65 03 04 02 01 05 00 04 20 || hash`, type 01 padding to the key size, built by
   `RSAPadding`), then one raw RSA operation on the card with the signing key.
5. Serialize the document with the declaration above and return it as Base64 without padding.

The private key never leaves the card. eKarta sends the card the block to sign and gets the signature back.

---

## 6. Example exchange

```
S→ {"operation":"ON_OPEN_EVENT","status":0,"payload":{"appName":"SmartBox","appVersion":"2.0.0","appBuild":1,"osName":"Mac OS X","osVersion":"15.5","osArch":"aarch64"}}
C→ {"operation":"GET_INFO","input":{"sbSession":"<uuid>","host":"eporezi.purs.gov.rs","language":"sr-Cyrl-RS"}}
S→ {"operation":"GET_INFO","status":0,"payload":{}}
C→ {"operation":"GET_PROVIDERS"}
S→ {"operation":"GET_PROVIDERS","status":0,"payload":{"providers":[{"id":3,"name":"Ministarstvo unutrašnjih poslova CA"}]}}
C→ {"operation":"GET_TERMINALS","input":{"providerId":3}}
S→ {"operation":"GET_TERMINALS","status":0,"payload":{"terminals":[{"id":0,"name":"<reader name>"}]}}
C→ {"operation":"GET_CERTIFICATES","input":{"terminalId":0,"pin":"<PIN>"}}
S→ {"operation":"GET_CERTIFICATES","status":0,"payload":{"certificates":[{"alias":"MUP-<FID>","name":"<Ime Prezime>"}]}}
     (wrong PIN: {"operation":"GET_CERTIFICATES","status":1440}; blocked: 1441)
C→ {"operation":"GET_SIGNED_XML","input":{"certificate":{"alias":"MUP-<FID>","name":"<Ime Prezime>"},"pin":"<PIN>","xml":"<base64 xml>"}}
S→ {"operation":"GET_SIGNED_XML","status":0,"payload":{"xml":"<base64 signed xml, no padding>"}}
```

`S` is eKarta, `C` is the ePorezi page.

---

## 7. What happens to the PIN and the data

- The PIN arrives from the ePorezi page over the loopback connection, goes to the card in a VERIFY command and is not
  stored or logged.
- The signed document goes back to the page that asked for it. eKarta sends nothing to any other address.
- The server listens only while eKarta is running, only on loopback, and only for the ePorezi origin.
