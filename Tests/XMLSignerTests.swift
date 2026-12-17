// XMLSignerTests.swift
// XMLDSig potpis za ePoreze: proveravamo ga nezavisno (digest celog dokumenta bez potpisa,
// RSA potpis nad kanonikalizovanim SignedInfo), plus PKCS#1 blok za karticu i polja sertifikata.

import CryptoKit
import XCTest

final class XMLSignerTests: XCTestCase {

    /// Samopotpisan test sertifikat: C=RS, O=MUP Test, GN=PETAR, SN=PETROVIĆ,
    /// serialNumber=PNORS-0101990710000, CN=PETAR PETROVIĆ 0101990710000; keyUsage=nonRepudiation;
    /// serijski broj 0x0123456789ABCDEF01; važi 2026-12-09 … 2126-11-15.
    static let certificateDER = Data(base64Encoded: "MIIDrTCCApWgAwIBAgIJASNFZ4mrze8BMA0GCSqGSIb3DQEBCwUAMIGKMQswCQYDVQQGEwJSUzERMA8GA1UECgwITVVQIFRlc3QxDjAMBgNVBCoMBVBFVEFSMRIwEAYDVQQEDAlQRVRST1ZJxIYxHDAaBgNVBAUTE1BOT1JTLTAxMDE5OTA3MTAwMDAxJjAkBgNVBAMMHVBFVEFSIFBFVFJPVknEhiAwMTAxOTkwNzEwMDAwMCAXDTI2MTIwOTIyMjk0MVoYDzIxMjYxMTE1MjIyOTQxWjCBijELMAkGA1UEBhMCUlMxETAPBgNVBAoMCE1VUCBUZXN0MQ4wDAYDVQQqDAVQRVRBUjESMBAGA1UEBAwJUEVUUk9WScSGMRwwGgYDVQQFExNQTk9SUy0wMTAxOTkwNzEwMDAwMSYwJAYDVQQDDB1QRVRBUiBQRVRST1ZJxIYgMDEwMTk5MDcxMDAwMDCCASIwDQYJKoZIhvcNAQEBBQADggEPADCCAQoCggEBAN/UpQMHdJvmNzIxjBADy23B/RG4Ydh6pvoYpTv1DYWFbsKIo6tB7u1jnqy29HNm50ACQ7t0bDqaUjY1gIkMasKzg1q6vbG2pLN+xRvpO3kGZ/mp5Hc08b53fRqFAx7mRmRhxB3I/rzyHGU46YRDHoOYjV/M1h9eMAH+p0XzjX+GFrsaIRNY9nkaez5zSLFfL0ashFxUtjhmTlsVkOAUr8k+hCVs3cFc1jnjN5wwm2YNaCsAIu42eAbfez7AYwYs3H3IA4SbDX1gaV3nadPfk7tsg0DchRrNkxybJP8M+qFlbQgrrV+JHkQdN8Gynrc142ZS1tultqXM62ubEQ4I5j0CAwEAAaMSMBAwDgYDVR0PAQH/BAQDAgZAMA0GCSqGSIb3DQEBCwUAA4IBAQC7FPqH8pwwhDMctsOkFDylpYYGImbRweXtIVCoGqf3p38dQxez2mlJfhjJK8epwUlnhb9wNzf0nJRbHsv5ZQkZd4hHTyJ5RgcpkuuNmzni5qCXXzMTH6f8puYSHCUTDd4B8XMvb3yV3iYDH3NVZJVJhLTaDi7uM53W0tbElmkW6PAOkV9k29q+F4L35FRsr0a2Q+IExiswdRGfCTiRCVmWb1b+7reW2vif+8T0CqTTKZxqeptOChFN0Ktcq0dEOoHlVGzEoeq8SbXECAbVgKxJJjIX1GDvEhAymKDBDA/yfRF6otmP0CkBc/Az/NyIm5wmRyv6ua/yAyU/ZOhDuE1H")!

    private let key = SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary, nil)!
    private var signedMessages: [Data] = []

    /// Potpisuje kao kartica: PKCS#1 blok iz RSAPadding, pa sirov RSA (isti put kao SmartBoxCardBackend).
    private func signXML(_ xml: String) throws -> String {
        let base64 = try XMLSigner.sign(base64XML: Data(xml.utf8).base64EncodedString()) { message in
            signedMessages.append(message)
            let block = try RSAPadding.pkcs1SHA256(message: message, modulusBytes: 256)
            let signature = SecKeyCreateSignature(key, .rsaSignatureRaw, block as CFData, nil)! as Data
            return (signature, Self.certificateDER)
        }
        XCTAssertFalse(base64.hasSuffix("="))
        return String(decoding: XMLSigner.decodeBase64(base64)!, as: UTF8.self)
    }

    private func text(of tag: String, in xml: String) -> String? {
        guard let start = xml.range(of: "<\(tag)>"), let end = xml.range(of: "</\(tag)>", range: start.upperBound..<xml.endIndex)
        else { return nil }
        return String(xml[start.upperBound..<end.lowerBound])
    }

    // MARK: Potpis

    func testEnvelopedSignatureIsTheLastChildOfTheRoot() throws {
        let signed = try signXML(#"<?xml version="1.0" encoding="UTF-8"?><zahtev><korisnik>42</korisnik></zahtev>"#)
        XCTAssertTrue(signed.hasPrefix(#"<?xml version="1.0" encoding="UTF-8" standalone="no"?><zahtev><korisnik>42</korisnik><Signature xmlns="http://www.w3.org/2000/09/xmldsig#"><SignedInfo>"#), signed)
        XCTAssertTrue(signed.hasSuffix("</Signature></zahtev>"), signed)
        for fragment in [
            #"<CanonicalizationMethod Algorithm="http://www.w3.org/TR/2001/REC-xml-c14n-20010315"/>"#,
            #"<SignatureMethod Algorithm="http://www.w3.org/2001/04/xmldsig-more#rsa-sha256"/>"#,
            #"<Reference URI=""><Transforms><Transform Algorithm="http://www.w3.org/2000/09/xmldsig#enveloped-signature"/></Transforms><DigestMethod Algorithm="http://www.w3.org/2001/04/xmlenc#sha256"/><DigestValue>"#,
            "</SignedInfo><SignatureValue>",
            "</SignatureValue><KeyInfo><X509Data><X509Certificate>\(Self.certificateDER.base64EncodedString())</X509Certificate><X509IssuerSerial><X509IssuerName>",
            "<X509SerialNumber>20988295479420645121</X509SerialNumber></X509IssuerSerial><X509SubjectName>CN=PETAR PETROVIĆ 0101990710000, SERIALNUMBER=PNORS-0101990710000, SURNAME=PETROVIĆ, GIVENNAME=PETAR, O=MUP Test, C=RS</X509SubjectName></X509Data></KeyInfo>",
        ] {
            XCTAssertTrue(signed.contains(fragment), "nema: \(fragment)\nu: \(signed)")
        }
    }

    func testDigestCoversTheCanonicalDocumentWithoutTheSignature() throws {
        // Atributi obrnutim redom, razmaci, prazan element i komentar: C14N ih normalizuje.
        let xml = "<zahtev b=\"2\"   a=\"1\">\n  <x/><!-- komentar -->\n</zahtev>"
        let signed = try signXML(xml)
        let canonical = "<zahtev a=\"1\" b=\"2\">\n  <x></x>\n</zahtev>"
        let expected = Data(SHA256.hash(data: Data(canonical.utf8))).base64EncodedString()
        XCTAssertEqual(text(of: "DigestValue", in: signed), expected)
    }

    func testSignatureVerifiesOverCanonicalSignedInfoWithInheritedNamespaces() throws {
        let signed = try signXML(#"<z:zahtev xmlns:z="urn:purs" xmlns="urn:default"><z:id>1</z:id></z:zahtev>"#)
        let message = try XCTUnwrap(signedMessages.first)
        let signedInfo = String(decoding: message, as: UTF8.self)
        // Inclusive C14N: xmlns sa korena se prepisuje na SignedInfo; default ns menja Signature.
        XCTAssertTrue(signedInfo.hasPrefix(#"<SignedInfo xmlns="http://www.w3.org/2000/09/xmldsig#" xmlns:z="urn:purs"><CanonicalizationMethod Algorithm="http://www.w3.org/TR/2001/REC-xml-c14n-20010315"></CanonicalizationMethod>"#), signedInfo)
        XCTAssertTrue(signedInfo.hasSuffix("</DigestValue></Reference></SignedInfo>"), signedInfo)

        let signatureValue = try XCTUnwrap(text(of: "SignatureValue", in: signed).flatMap { Data(base64Encoded: $0) })
        let publicKey = SecKeyCopyPublicKey(key)!
        XCTAssertTrue(SecKeyVerifySignature(publicKey, .rsaSignatureMessagePKCS1v15SHA256, message as CFData,
                                            signatureValue as CFData, nil))
    }

    func testRejectsBadInputBeforeSigning() {
        var called = false
        let sign: (Data) throws -> (signature: Data, certificate: Data) = { _ in called = true; return (Data(), Data()) }
        XCTAssertThrowsError(try XMLSigner.sign(base64XML: "<a/>", sign: sign))
        XCTAssertThrowsError(try XMLSigner.sign(base64XML: Data("nije xml".utf8).base64EncodedString(), sign: sign))
        XCTAssertFalse(called, "kartica ne sme da potpiše kad ulaz ne valja")
    }

    func testAcceptsBase64WithoutPadding() {
        XCTAssertEqual(XMLSigner.decodeBase64("PGEvPg"), Data("<a/>".utf8))
    }

    // MARK: PKCS#1 blok

    func testPKCS1BlockForTheCard() throws {
        let block = try RSAPadding.pkcs1SHA256(message: Data("abc".utf8), modulusBytes: 256)
        XCTAssertEqual(block.count, 256)
        XCTAssertEqual(Array(block.prefix(2)), [0x00, 0x01])
        let digestInfoStart = 256 - 51
        XCTAssertTrue(block[2..<(digestInfoStart - 1)].allSatisfy { $0 == 0xFF })
        XCTAssertEqual(block[digestInfoStart - 1], 0x00)
        XCTAssertEqual(block.suffix(51), RSAPadding.sha256DigestInfo + Data(SHA256.hash(data: Data("abc".utf8))))
        XCTAssertThrowsError(try RSAPadding.pkcs1SHA256(message: Data(), modulusBytes: 61))
    }

    // MARK: Sertifikat

    func testCertificateFieldsInJavaForm() throws {
        let info = try XCTUnwrap(CertificateInfo(der: Self.certificateDER))
        XCTAssertEqual(info.serialNumber, "20988295479420645121")
        XCTAssertEqual(info.subjectJava,
                       "CN=PETAR PETROVIĆ 0101990710000, SERIALNUMBER=PNORS-0101990710000, SURNAME=PETROVIĆ, GIVENNAME=PETAR, O=MUP Test, C=RS")
        XCTAssertEqual(info.issuerRFC2253,
                       "CN=PETAR PETROVIĆ 0101990710000,2.5.4.5=#1313504e4f52532d30313031393930373130303030,2.5.4.4=#0c09504554524f5649c486,2.5.4.42=#0c055045544152,O=MUP Test,C=RS")
        XCTAssertEqual(info.holderName, "PETAR PETROVIĆ")
        XCTAssertTrue(info.isValid(at: Date(timeIntervalSince1970: 1_900_000_000)))
        XCTAssertFalse(info.isValid(at: Date(timeIntervalSince1970: 1_700_000_000)))
    }

    func testDecimalSerial() {
        XCTAssertEqual(CertificateInfo.decimal(Data([0x00])), "0")
        XCTAssertEqual(CertificateInfo.decimal(Data([0x00, 0xFF])), "255")
        XCTAssertEqual(CertificateInfo.decimal(Data([0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])),
                       "18446744073709551616")
    }
}
