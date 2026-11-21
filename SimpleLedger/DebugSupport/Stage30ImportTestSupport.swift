#if DEBUG
import Foundation

/// UI tests of the 3.0 CSV import cannot drive the system file picker. With
/// `-stage30-import-test`, "选择 CSV 文件" reads the file given (base64) in
/// `STAGE30_IMPORT_CSV`, named `STAGE30_IMPORT_NAME`. Test launches only.
enum Stage30ImportTestSupport {
    static var injectedFile: (name: String, data: Data)? {
        let process = ProcessInfo.processInfo
        guard process.arguments.contains("-stage30-import-test"),
              let encoded = process.environment["STAGE30_IMPORT_CSV"],
              let data = Data(base64Encoded: encoded) else { return nil }
        return (process.environment["STAGE30_IMPORT_NAME"] ?? "测试.csv", data)
    }
}
#endif
