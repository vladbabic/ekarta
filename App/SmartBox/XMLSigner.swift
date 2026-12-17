// XMLSigner.swift
// XMLDSig potpis XML-a za prijavu na ePoreze, isti kao u SmartBox-u (`SmartCardUtil.signXML`):
// enveloped potpis kao poslednje dete korena, Reference URI="", inclusive C14N 1.0,
// RSA-SHA256, KeyInfo/X509Data = sertifikat + IssuerSerial + SubjectName.
// Ulaz i izlaz su Base64 (izlaz bez '=' dopune), kao na žici.

import CryptoKit
import Foundation
import libxml2

enum XMLSigner {

    enum Failure: LocalizedError {
        case notBase64
        case notXML
        case canonicalization
        case certificate
        case serialization

        var errorDescription: String? {
            switch self {
            case .notBase64: return "XML za potpis nije Base64."
            case .notXML: return "XML za potpis nije ispravan."
            case .canonicalization: return "Kanonikalizacija XML-a nije uspela."
            case .certificate: return "Sertifikat sa kartice nije moguće pročitati."
            case .serialization: return "Potpisani XML nije moguće zapisati."
            }
        }
    }

    static let dsigNamespace = "http://www.w3.org/2000/09/xmldsig#"
    static let c14nAlgorithm = "http://www.w3.org/TR/2001/REC-xml-c14n-20010315"
    static let signatureAlgorithm = "http://www.w3.org/2001/04/xmldsig-more#rsa-sha256"
    static let digestAlgorithm = "http://www.w3.org/2001/04/xmlenc#sha256"
    static let envelopedTransform = "http://www.w3.org/2000/09/xmldsig#enveloped-signature"
    /// Java `Transformer` piše ovu deklaraciju (standalone="no"), odmah pa koren.
    static let declaration = #"<?xml version="1.0" encoding="UTF-8" standalone="no"?>"#

    /// - Parameter sign: potpisuje (RSA-SHA256, PKCS#1 v1.5) kanonikalizovan SignedInfo;
    ///   vraća potpis i DER sertifikata kojim je potpisano.
    static func sign(base64XML: String,
                     sign: (Data) throws -> (signature: Data, certificate: Data)) throws -> String {
        guard let xml = decodeBase64(base64XML) else { throw Failure.notBase64 }
        let document = try Document(xml)
        let signed = try document.sign(with: sign)
        return signed.base64EncodedString().replacingOccurrences(of: "=", with: "")
    }

    /// Java `Base64.getDecoder()`: standardna azbuka, dopuna nije obavezna.
    static func decodeBase64(_ text: String) -> Data? {
        let padded = text + String(repeating: "=", count: (4 - text.count % 4) % 4)
        return Data(base64Encoded: padded)
    }

    // MARK: libxml2

    private final class Document {
        let doc: xmlDocPtr
        let root: xmlNodePtr

        init(_ xml: Data) throws {
            let options = Int32(XML_PARSE_NONET.rawValue)
            guard let doc = xml.withUnsafeBytes({ buffer -> xmlDocPtr? in
                guard let base = buffer.baseAddress?.assumingMemoryBound(to: CChar.self) else { return nil }
                return xmlReadMemory(base, Int32(buffer.count), nil, nil, options)
            }) else { throw Failure.notXML }
            guard let root = xmlDocGetRootElement(doc) else {
                xmlFreeDoc(doc)
                throw Failure.notXML
            }
            self.doc = doc
            self.root = root
        }

        deinit { xmlFreeDoc(doc) }

        func sign(with sign: (Data) throws -> (signature: Data, certificate: Data)) throws -> Data {
            // Enveloped transform = dokument bez Signature elementa, a njega još nema.
            let digest = Data(SHA256.hash(data: try canonicalize(subtree: nil)))

            let signature = element("Signature", in: root)
            let ns = xmlNewNs(signature, XMLSigner.dsigNamespace, nil)
            xmlSetNs(signature, ns)

            let signedInfo = element("SignedInfo", in: signature, ns: ns)
            element("CanonicalizationMethod", in: signedInfo, ns: ns, algorithm: XMLSigner.c14nAlgorithm)
            element("SignatureMethod", in: signedInfo, ns: ns, algorithm: XMLSigner.signatureAlgorithm)
            let reference = element("Reference", in: signedInfo, ns: ns)
            xmlNewProp(reference, "URI", "")
            let transforms = element("Transforms", in: reference, ns: ns)
            element("Transform", in: transforms, ns: ns, algorithm: XMLSigner.envelopedTransform)
            element("DigestMethod", in: reference, ns: ns, algorithm: XMLSigner.digestAlgorithm)
            element("DigestValue", in: reference, ns: ns, text: digest.base64EncodedString())

            let (signatureValue, certificateDER) = try sign(try canonicalize(subtree: signedInfo))
            guard let certificate = CertificateInfo(der: certificateDER) else { throw Failure.certificate }

            element("SignatureValue", in: signature, ns: ns, text: signatureValue.base64EncodedString())
            let keyInfo = element("KeyInfo", in: signature, ns: ns)
            let x509Data = element("X509Data", in: keyInfo, ns: ns)
            element("X509Certificate", in: x509Data, ns: ns, text: certificateDER.base64EncodedString())
            let issuerSerial = element("X509IssuerSerial", in: x509Data, ns: ns)
            element("X509IssuerName", in: issuerSerial, ns: ns, text: certificate.issuerRFC2253)
            element("X509SerialNumber", in: issuerSerial, ns: ns, text: certificate.serialNumber)
            element("X509SubjectName", in: x509Data, ns: ns, text: certificate.subjectJava)

            return try serialize()
        }

        @discardableResult
        private func element(_ name: String, in parent: xmlNodePtr, ns: xmlNsPtr? = nil,
                             algorithm: String? = nil, text: String? = nil) -> xmlNodePtr {
            // xmlNewTextChild escape-uje tekst (&, <) — imena iz sertifikata mogu da ih sadrže.
            let node = xmlNewTextChild(parent, ns, name, text)!
            if let algorithm { xmlNewProp(node, "Algorithm", algorithm) }
            return node
        }

        /// Inclusive C14N 1.0 bez komentara: celog dokumenta (subtree nil) ili jednog elementa
        /// u kontekstu dokumenta (nasleđeni xmlns se prepisuju na njega, kako C14N traži).
        private func canonicalize(subtree: xmlNodePtr?) throws -> Data {
            guard let buffer = xmlAllocOutputBuffer(nil) else { throw Failure.canonicalization }
            defer { xmlOutputBufferClose(buffer) }
            let visible: xmlC14NIsVisibleCallback? = subtree == nil ? nil : { target, node, parent in
                guard let target, let node else { return 0 }
                // Za atribute i xmlns čvorove gledamo element na kome su.
                let type = UnsafeRawPointer(node).load(fromByteOffset: MemoryLayout<UnsafeMutableRawPointer?>.size,
                                                       as: xmlElementType.self)
                var current: xmlNodePtr? = (type == XML_NAMESPACE_DECL || type == XML_ATTRIBUTE_NODE) ? parent : node
                while let n = current {
                    if UnsafeMutableRawPointer(n) == target { return 1 }
                    current = n.pointee.parent
                }
                return 0
            }
            let result = xmlC14NExecute(doc, visible, subtree.map { UnsafeMutableRawPointer($0) },
                                        Int32(XML_C14N_1_0.rawValue), nil, 0, buffer)
            guard result >= 0, let content = xmlOutputBufferGetContent(buffer) else {
                throw Failure.canonicalization
            }
            return Data(bytes: content, count: Int(xmlOutputBufferGetSize(buffer)))
        }

        /// Ceo dokument kao UTF-8, sa Java deklaracijom umesto libxml2-ove.
        private func serialize() throws -> Data {
            var memory: UnsafeMutablePointer<xmlChar>?
            var size: Int32 = 0
            xmlDocDumpMemoryEnc(doc, &memory, &size, "UTF-8")
            guard let memory else { throw Failure.serialization }
            defer { xmlFree(memory) }
            var text = String(decoding: UnsafeBufferPointer(start: memory, count: Int(size)), as: UTF8.self)
            if text.hasPrefix("<?xml"), let end = text.range(of: "?>") {
                text.removeSubrange(text.startIndex..<end.upperBound)
                if text.hasPrefix("\n") { text.removeFirst() }
            }
            while text.hasSuffix("\n") { text.removeLast() }
            return Data((XMLSigner.declaration + text).utf8)
        }
    }
}
