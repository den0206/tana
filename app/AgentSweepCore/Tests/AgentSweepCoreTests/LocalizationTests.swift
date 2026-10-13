import Foundation
import Testing
@testable import AgentSweepCore

@Suite struct LocalizationTests {
    @Test func japaneseResourcesCoverSafetyAndDataLossWarnings() throws {
        let path = try #require(Bundle.module.path(forResource: "ja", ofType: "lproj"))
        let japanese = try #require(Bundle(path: path))
        for (key, expected) in [
            ("Protected", "保護対象"), ("In Use", "使用中"), ("Review Required", "要確認"),
            ("Unknown", "未検証"), ("Generated images", "生成画像"),
            ("Unverified items move only after you confirm the risk.", "未検証の項目は、リスクを確認した場合だけ移動します。"),
            ("Conversation transcript. Removing it loses the conversation and the ability to resume it.", "会話の本文です。削除すると会話が失われ、再開できなくなります。"),
        ] {
            #expect(japanese.localizedString(forKey: key, value: nil, table: nil) == expected)
        }
        let pathText = "/synthetic/project/session.jsonl"
        let message = String(localized: "Something already exists at \(pathText). Nothing was overwritten.", bundle: japanese)
        #expect(message == "\(pathText)にはすでに項目があります。上書きはしていません。")
    }
}
