import SwiftUI
import UniformTypeIdentifiers

/// 用于 iOS 系统「文件」App 导出与导入 JSON 备份的 FileDocument 封装
struct BackupTransferDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    var jsonData: Data

    init(jsonData: Data) {
        self.jsonData = jsonData
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.jsonData = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: jsonData)
    }
}
