import Foundation

/// What can change if the reader repeats the same operation on the same bytes?
/// Deterministic parsing failures call for a new file or changed settings.
struct ImportIssue: Equatable, Sendable {
    let message: String
    let canRetry: Bool

    init(_ error: Error, name: String = "") {
        var e: NSError? = error as NSError
        for _ in 0..<5 {
            guard let current = e else { break }
            if (current.domain == NSCocoaErrorDomain && current.code == NSFileWriteOutOfSpaceError)
                || (current.domain == NSPOSIXErrorDomain && current.code == Int(ENOSPC)) {
                message = "存储空间不足。请在系统设置中腾出空间，然后重试。"
                canRetry = true; return
            }
            if current.domain == NSCocoaErrorDomain &&
                [NSFileReadNoPermissionError, NSFileReadNoSuchFileError].contains(current.code) {
                message = "无法访问源文件。请确认文件已下载到本机，并从「文件」重新选择。"
                canRetry = false; return
            }
            e = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        if let issue = error as? ImportError {
            switch issue {
            case .archive:
                let kind = (name as NSString).pathExtension.lowercased() == "epub" ? "EPUB" : "ZIP"
                message = "\(kind) 文件不完整或校验未通过。请重新获取完整文件再导入。"
            case .epub: message = "无法读取 EPUB 的正文目录，或该书使用固定版式。请改用有效的可重排 EPUB。"
            case .tooLarge: message = "源文件或展开后的内容超过导入上限。单个源文件最多 80 MiB；请拆分文本或精简书内资源后重新选择。"
            case .unsupportedCompression: message = "压缩方式不受支持。请将文件重新打包为 ZIP 的存储或 Deflate 格式。"
            case .protected: message = "该文件受到保护或已加密。请从来源取得可正常打开的无加密版本。"
            case .archiveLimit: message = "ZIP 最多导入 200 个文件，总展开量不超过 160 MiB。请拆成较小的包再选择。"
            default: message = issue.localizedDescription
            }
            canRetry = false; return
        }
        message = error.localizedDescription
        canRetry = true
    }
}
