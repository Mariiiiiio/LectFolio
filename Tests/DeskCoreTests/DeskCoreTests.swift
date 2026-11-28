import XCTest
import CryptoKit
import Security
import PDFKit
@testable import DeskCore

final class DeskCoreTests: XCTestCase {
    func testTaskRoutesPersistIndependentlyAndNeverSilentlyFallback() throws {
        var routes = ModelRouting()
        for task in TextTask.allCases {
            XCTAssertEqual(routes[task], "gpt-6.1-sol")
        }
        routes[.translation] = "another-account-model"
        let restored = try JSONDecoder().decode(ModelRouting.self, from: JSONEncoder().encode(routes))
        XCTAssertEqual(restored.translation, "another-account-model")
        XCTAssertEqual(restored.summary, "gpt-6.1-sol")
        XCTAssertEqual(restored.finalReview, "gpt-6.1-sol")
        XCTAssertThrowsError(try restored.validatedModel(for: .summary, available: ["another-account-model"]))
        XCTAssertEqual(try restored.validatedModel(for: .translation, available: ["another-account-model"]), "another-account-model")
    }

    func testFinalReviewSurvivesRestartProtectsEditsAndCompletesOnce() throws {
        var session = Session()
        let source = Transcript(start: 0, end: 5, english: "Source facts.")
        session.transcripts = [source]
        session.notes = [Note(id: "overview", text: "原摘要", sourceIDs: [source.id])]
        session.summarizedCount = 1
        session.ended = true
        session.requestFinalReview()
        session = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(session))
        XCTAssertTrue(session.needsFinalReview)
        session.editNote("overview", text: "我的修改")
        let guide = StudyGuideFixture.guide(source: source.id)
        try session.finishStudyGuide(guide)
        XCTAssertEqual(session.notes[0].text, "我的修改")
        XCTAssertNil(session.notes[0].suggestion)
        session = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(session))
        XCTAssertFalse(session.needsFinalReview)
        XCTAssertEqual(session.studyGuide, guide)
        XCTAssertThrowsError(try session.finishStudyGuide(guide))
    }

    func testFailedFinalReviewRemainsPendingAndLegacySessionsStillDecode() throws {
        var session = Session()
        session.transcripts = [Transcript(start: 0, end: 5, english: "Source")]
        session.ended = true
        session.requestFinalReview()
        XCTAssertThrowsError(try session.finishStudyGuide(StudyGuide.parse(
            StudyGuideFixture.reply(source: UUID()), transcripts: session.transcripts)))
        XCTAssertTrue(session.needsFinalReview)
        XCTAssertTrue(session.notes.isEmpty)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(session)) as? [String: Any])
        legacy.removeValue(forKey: "finalReviewPending")
        let restored = try JSONDecoder().decode(Session.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertFalse(restored.needsFinalReview)
        XCTAssertEqual(restored.transcripts.count, 1)
        var empty = Session()
        empty.ended = true
        empty.requestFinalReview()
        XCTAssertFalse(empty.needsFinalReview)
    }

    func testAppliedHandoutTakesPrecedenceAndOriginalRemainsAfterReload() throws {
        var session = Session()
        session.handout = Handout(title: "本課", terms: [
            HandoutTerm(english: "Support vector machine", acronym: "SVM", translation: "支援向量機", misheard: ["SPM"])
        ])
        session.classroomVocabulary = Handout(title: "詞彙庫", terms: [
            HandoutTerm(english: "Support vector machine", acronym: "SVM", translation: "舊譯", misheard: ["SPM"]),
            HandoutTerm(english: "hinge loss", translation: "鉸鏈損失")
        ])
        let original = "We use an SPM with hinge loss."
        let corrected = session.courseTerms.correct(original)
        session.transcripts = [Transcript(start: 0, end: 2, english: original, correctedEnglish: corrected)]
        let restored = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(session))
        XCTAssertEqual(restored.transcripts[0].english, original)
        XCTAssertEqual(restored.transcripts[0].effectiveEnglish, "We use an Support vector machine with hinge loss.")
        let glossary = restored.courseTerms.terminologyContext(for: corrected)
        XCTAssertTrue(glossary.contains("支援向量機"))
        XCTAssertTrue(glossary.contains("鉸鏈損失"))
        XCTAssertFalse(glossary.contains("舊譯"))
    }

    func testEditsMadeWhileSummaryRunsBecomeSuggestions() throws {
        var session = Session()
        let source = Transcript(start: 8, end: 12, english: "Keep human edits.")
        session.transcripts = [source]
        session.notes = [Note(id: "overview", text: "舊摘要", sourceIDs: [source.id])]
        let snapshot = ["overview": 0]
        session.editNote("overview", text: "我的手動修改")
        try session.merge([NoteUpdate(id: "overview", text: "新的 AI 摘要", sourceIDs: [source.id])], snapshot: snapshot, through: 1)
        XCTAssertEqual(session.notes[0].text, "我的手動修改")
        XCTAssertEqual(session.notes[0].suggestion, "新的 AI 摘要")
        session.acceptSuggestion("overview")
        XCTAssertEqual(session.notes[0].text, "新的 AI 摘要")
        XCTAssertTrue(session.notes[0].protected)
        XCTAssertNil(session.notes[0].suggestion)
    }

    func testInvalidSourceDoesNotPartiallyApplySummary() throws {
        var session = Session()
        let source = Transcript(start: 0, end: 2, english: "Known source")
        session.transcripts = [source]
        XCTAssertThrowsError(try session.merge([
            NoteUpdate(id: "good", text: "有效", sourceIDs: [source.id]),
            NoteUpdate(id: "bad", text: "捏造來源", sourceIDs: [UUID()])
        ], snapshot: [:], through: 1))
        XCTAssertTrue(session.notes.isEmpty)
        XCTAssertEqual(session.summarizedCount, 0)
    }

    func testNewSpeechDuringSummaryRemainsQueued() throws {
        var session = Session()
        session.transcripts = [Transcript(start: 0, end: 1, english: "First"), Transcript(start: 1, end: 2, english: "Second")]
        try session.merge([NoteUpdate(id: "overview", text: "第一段", sourceIDs: [session.transcripts[0].id])], snapshot: [:], through: 1)
        XCTAssertEqual(session.summarizedCount, 1)
        XCTAssertFalse(session.summaryRequested)
        XCTAssertEqual(session.transcripts.count - session.summarizedCount, 1)
    }

    func testOfflineQueueAndProtectedEditsSurviveRestart() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try SessionStore(directory: directory)
        var session = Session()
        session.transcripts = [Transcript(start: 30, end: 45, english: "Offline transcript")]
        session.summaryRequested = true
        session.notes = [Note(id: "manual", text: "筆記")]
        session.editNote("manual", text: "人工保留")
        try store.save(session)
        let restored = try XCTUnwrap(store.loadAll().first)
        XCTAssertEqual(restored.pendingTranslations, 1)
        XCTAssertTrue(restored.summaryRequested)
        XCTAssertTrue(restored.notes[0].protected)
        XCTAssertEqual(restored.notes[0].text, "人工保留")
    }

    func testPartialStreamNeverCountsAsSuccess() throws {
        var stream = ResponseStream()
        try stream.consume(Data(#"{"type":"response.output_text.delta","delta":"部分翻譯"}"#.utf8))
        XCTAssertThrowsError(try stream.result())
        XCTAssertThrowsError(try stream.consume(Data(#"{"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}}"#.utf8))) { error in
            XCTAssertTrue((error as? InferenceError)?.requiresAction == true)
        }
    }

    func testCompleteStreamPreservesUnicode() throws {
        var stream = ResponseStream()
        for delta in ["繁體", "中文"] {
            try stream.consume(JSONSerialization.data(withJSONObject: ["type": "response.output_text.delta", "delta": delta]))
        }
        try stream.consume(Data(#"{"type":"response.completed","response":{"usage":{"input_tokens":19,"output_tokens":8,"total_tokens":27}}}"#.utf8))
        XCTAssertEqual(stream.usage, TokenUsage(input: 19, output: 8))
        XCTAssertEqual(try stream.result(), "繁體中文")
    }

    func testIdentityRejectsTamperingNonceAudienceAndExpiry() throws {
        let key = P256.Signing.PrivateKey()
        let publicData = key.publicKey.x963Representation
        let jwks = try JSONSerialization.data(withJSONObject: ["keys": [[
            "kty": "EC", "crv": "P-256", "kid": "test", "alg": "ES256",
            "x": Identity.base64URL(publicData.subdata(in: 1..<33)), "y": Identity.base64URL(publicData.subdata(in: 33..<65))
        ]]])
        let now = Date()
        func token(expiry: Double, nonce: String = "nonce") throws -> String {
            let header = Identity.base64URL(try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": "test"]))
            let payload = Identity.base64URL(try JSONSerialization.data(withJSONObject: [
                "iss": "https://auth.openai.com", "sub": "user", "aud": ["client"], "nonce": nonce,
                "iat": now.timeIntervalSince1970, "exp": expiry
            ]))
            let message = header + "." + payload
            return message + "." + Identity.base64URL(try key.signature(for: Data(message.utf8)).rawRepresentation)
        }
        let valid = try token(expiry: now.timeIntervalSince1970 + 60)
        XCTAssertEqual(try Identity.validate(valid, jwks: jwks, clientID: "client", nonce: "nonce")["sub"] as? String, "user")
        XCTAssertThrowsError(try Identity.validate(valid, jwks: jwks, clientID: "wrong", nonce: "nonce"))
        XCTAssertThrowsError(try Identity.validate(valid, jwks: jwks, clientID: "client", nonce: "wrong"))
        XCTAssertThrowsError(try Identity.validate(token(expiry: now.timeIntervalSince1970 - 60), jwks: jwks, clientID: "client", nonce: "nonce"))
        let parts = valid.split(separator: ".")
        let tampered = parts.prefix(2).joined(separator: ".") + "." + Identity.base64URL(Data(repeating: 0, count: 64))
        XCTAssertThrowsError(try Identity.validate(tampered, jwks: jwks, clientID: "client", nonce: "nonce"))
    }

    func testPKCEUsesRFC7636Vector() {
        XCTAssertEqual(Identity.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    func testRSAIdentitySignatureFromPublishedJWKShape() throws {
        let privateKey = try XCTUnwrap(SecKeyCreateRandomKey([
            kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048
        ] as CFDictionary, nil))
        let publicKey = try XCTUnwrap(SecKeyCopyPublicKey(privateKey))
        let der = try XCTUnwrap(SecKeyCopyExternalRepresentation(publicKey, nil)) as Data
        var cursor = 0
        func field(_ expected: UInt8) throws -> Data {
            XCTAssertEqual(der[cursor], expected); cursor += 1
            var length = Int(der[cursor]); cursor += 1
            if length & 128 != 0 {
                let bytes = length & 127; length = 0
                for _ in 0..<bytes { length = length * 256 + Int(der[cursor]); cursor += 1 }
            }
            let value = der.subdata(in: cursor..<(cursor + length))
            if expected != 0x30 { cursor += length }
            return value
        }
        _ = try field(0x30)
        let modulus = Data(try field(2).drop(while: { $0 == 0 }))
        let exponent = try field(2)
        let jwks = try JSONSerialization.data(withJSONObject: ["keys": [[
            "kty": "RSA", "kid": "rsa-test", "alg": "RS256", "n": Identity.base64URL(modulus), "e": Identity.base64URL(exponent)
        ]]])
        let header = Identity.base64URL(try JSONSerialization.data(withJSONObject: ["alg": "RS256", "kid": "rsa-test"]))
        let payload = Identity.base64URL(try JSONSerialization.data(withJSONObject: [
            "iss": "https://auth.openai.com", "aud": "client", "sub": "rsa-user", "nonce": "n",
            "iat": Date().timeIntervalSince1970, "exp": Date().timeIntervalSince1970 + 60
        ]))
        let message = header + "." + payload
        let signature = try XCTUnwrap(SecKeyCreateSignature(privateKey, .rsaSignatureMessagePKCS1v15SHA256, Data(message.utf8) as CFData, nil)) as Data
        let token = message + "." + Identity.base64URL(signature)
        XCTAssertEqual(try Identity.validate(token, jwks: jwks, clientID: "client", nonce: "n")["sub"] as? String, "rsa-user")
    }

    func testPDFPaginatesChineseAndOptionalTranscript() throws {
        var session = Session()
        session.title = "繁體中文測試筆記"
        let transcript = Transcript(start: 65, end: 72, english: "Unique transcript appendix marker.", chinese: "完整雙語逐字稿",
                                    correctedEnglish: "Corrected transcript appendix marker.")
        session.transcripts = [transcript]; session.summarizedCount = 1
        session.handout = Handout(title: "課程講義", keyPoints: [HandoutPoint(text: "講義提供額外範例。", pages: [3])])
        session.notes = [Note(id: "overview", text: "## 整場摘要\n" + Array(repeating: "模型需要學習可泛化的規律，並保留英文專有名詞。", count: 120).joined(separator: "\n"), sourceIDs: [transcript.id])]
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        try PDFExport.write(session, to: file)
        let notesOnly = try XCTUnwrap(PDFDocument(url: file))
        XCTAssertGreaterThan(notesOnly.pageCount, 1)
        XCTAssertTrue(notesOnly.string?.contains("繁體中文測試筆記") == true)
        XCTAssertFalse(notesOnly.string?.contains("Unique transcript") == true)
        XCTAssertTrue(notesOnly.string?.contains("講義第 3 頁") == true)
    }
}
