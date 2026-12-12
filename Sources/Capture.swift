import CoreGraphics
import Foundation
import ImageIO
import Vision

enum CaptureError: Error, LocalizedError {
    case permission, failed, noText, busy

    var errorDescription: String? {
        switch self {
        case .permission:
            return "请在「系统设置 → 隐私与安全性 → 屏幕与系统音频录制」中允许 PaneFold 录制屏幕，然后重新打开 PaneFold。"
        case .failed:
            return "无法处理截图，请重新框选后再试。"
        case .noText:
            return "没有识别到文字，请框选更清晰的文字区域。"
        case .busy:
            return "正在截图，请完成框选或按 Esc 取消。"
        }
    }
}

@MainActor
final class CaptureService {
    private var busy = false

    func capture() async throws -> Data? {
        guard !busy else { throw CaptureError.busy }
        busy = true
        defer { busy = false }
        // Ask only in response to a screenshot action, independently of tiling permissions.
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            throw CaptureError.permission
        }
        do {
            return try await Self.selectRegion()
        } catch {
            throw CaptureError.failed
        }
    }

    private nonisolated static func selectRegion() async throws -> Data? {
        let files = FileManager.default
        let folder = files.temporaryDirectory
            .appendingPathComponent("PaneFold-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: false,
                                  attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: folder) }

        let file = folder.appendingPathComponent("selection.png")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-i", "-s", "-x", "-t", "png", file.path]
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { task in
                continuation.resume(returning: task.terminationStatus)
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
        // Escape can exit with status 1 and no output file.
        guard process.terminationReason == .exit else { throw CaptureError.failed }
        if !files.fileExists(atPath: file.path), status == 0 || status == 1 { return nil }
        guard status == 0 else { throw CaptureError.failed }
        let data = try Data(contentsOf: file)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete else { throw CaptureError.failed }
        return data
    }
}

enum TextRecognition {
    static func recognize(_ png: Data) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
            request.usesLanguageCorrection = true
            do {
                try VNImageRequestHandler(data: png, options: [:]).perform([request])
            } catch {
                throw CaptureError.failed
            }
            let lines = (request.results ?? []).compactMap {
                $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines)
            }.filter { !$0.isEmpty }
            guard !lines.isEmpty else { throw CaptureError.noText }
            return lines.joined(separator: "\n")
        }.value
    }
}
