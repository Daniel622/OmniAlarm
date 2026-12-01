import Foundation
import AVFoundation

enum RingtoneImportError: LocalizedError {
    case unreadableAudioFile
    case conversionFailed(String)

    var errorDescription: String? {
        switch self {
        case .unreadableAudioFile:
            return "无法读取所选音频文件，请选择有效的 mp3 / m4a / wav / caf 音频。"
        case .conversionFailed(let detail):
            return "铃声转码失败：\(detail)"
        }
    }
}

struct CustomRingtoneFile: Identifiable, Equatable {
    var id: String { fileName }
    var fileName: String
    var durationSeconds: Double
    var fileURL: URL
}

/// 本地自定义铃声导入与自动裁剪转码引擎
/// - 将任意外部音频（mp3 / m4a / wav / caf）自动截取前 29.0 秒（严格满足 iOS 本地通知 30 秒硬限制）
/// - 统一转码为线性 PCM `.caf` 并存入沙盒 `Library/Sounds/`，使 iOS 26 `AlarmKit` 与 `UNNotificationSound` 在锁屏后台均可直接读取播放。
enum CustomRingtoneImporter {

    /// iOS 系统通知守护进程读取自定义铃声的标准目录：`Library/Sounds`
    static var librarySoundsDirectoryURL: URL {
        let lib = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
        let soundsDir = lib.appendingPathComponent("Sounds", isDirectory: true)
        try? FileManager.default.createDirectory(at: soundsDir, withIntermediateDirectories: true)
        return soundsDir
    }

    static let maxAllowedDurationSeconds: Double = 29.0

    static func listCustomRingtones() -> [CustomRingtoneFile] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: librarySoundsDirectoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var items: [CustomRingtoneFile] = []
        for url in urls where url.pathExtension.lowercased() == "caf" {
            let duration = (try? AVAudioPlayer(contentsOf: url).duration) ?? 0
            items.append(CustomRingtoneFile(
                fileName: url.lastPathComponent,
                durationSeconds: duration,
                fileURL: url
            ))
        }
        return items.sorted { $0.fileName < $1.fileName }
    }

    static func deleteCustomRingtone(fileName: String) {
        let target = librarySoundsDirectoryURL.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: target)
    }

    /// Imports an audio URL (with optional security scope), trims to <= 29.0s, and writes a 44.1kHz 16-bit PCM `.caf` into `Library/Sounds/`.
    static func importAndConvertAudio(from sourceURL: URL, preferredBaseName: String? = nil) throws -> CustomRingtoneFile {
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if scoped { sourceURL.stopAccessingSecurityScopedResource() }
        }

        let rawName = preferredBaseName ?? sourceURL.deletingPathExtension().lastPathComponent
        let sanitized = sanitizeFileName(rawName)
        let outputFileName = "\(sanitized).caf"
        let destURL = librarySoundsDirectoryURL.appendingPathComponent(outputFileName)

        let inputFile: AVAudioFile
        do {
            inputFile = try AVAudioFile(forReading: sourceURL)
        } catch {
            throw RingtoneImportError.unreadableAudioFile
        }

        let inFormat = inputFile.processingFormat
        let sampleRate = inFormat.sampleRate > 0 ? inFormat.sampleRate : 44100.0
        let maxFrames64 = Int64(sampleRate * maxAllowedDurationSeconds)
        let clampedFrames64 = max(0, min(inputFile.length, maxFrames64))
        let framesToRead = AVAudioFrameCount(min(clampedFrames64, Int64(UInt32.max)))

        guard framesToRead > 0,
              let readBuffer = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: framesToRead) else {
            throw RingtoneImportError.unreadableAudioFile
        }

        do {
            try inputFile.read(into: readBuffer, frameCount: framesToRead)
        } catch {
            throw RingtoneImportError.conversionFailed(error.localizedDescription)
        }

        try? FileManager.default.removeItem(at: destURL)

        let targetChannels = min(2, max(1, Int(inFormat.channelCount)))
        let writeBuffer: AVAudioPCMBuffer
        if Int(inFormat.channelCount) != targetChannels,
           let downmixFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: AVAudioChannelCount(targetChannels)),
           let converter = AVAudioConverter(from: inFormat, to: downmixFormat),
           let convertedBuffer = AVAudioPCMBuffer(pcmFormat: downmixFormat, frameCapacity: readBuffer.frameLength) {
            var convError: NSError?
            var provided = false
            converter.convert(to: convertedBuffer, error: &convError) { _, outStatus in
                if provided {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                provided = true
                outStatus.pointee = .haveData
                return readBuffer
            }
            writeBuffer = convertedBuffer.frameLength > 0 ? convertedBuffer : readBuffer
        } else {
            writeBuffer = readBuffer
        }

        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: Int(writeBuffer.format.channelCount),
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsFloatKey: false
        ]

        do {
            let outFile = try AVAudioFile(
                forWriting: destURL,
                settings: outputSettings,
                commonFormat: writeBuffer.format.commonFormat,
                interleaved: writeBuffer.format.isInterleaved
            )
            try outFile.write(from: writeBuffer)
        } catch {
            throw RingtoneImportError.conversionFailed(error.localizedDescription)
        }

        let finalDuration = Double(writeBuffer.frameLength) / sampleRate
        return CustomRingtoneFile(
            fileName: outputFileName,
            durationSeconds: finalDuration,
            fileURL: destURL
        )
    }

    static func resolvePlayableURL(for soundName: String) -> URL? {
        if soundName == AlarmItem.systemDefaultSoundName {
            return Bundle.main.url(forResource: "急促雷达强醒", withExtension: "caf")
        }
        // 1. Check sandbox Library/Sounds first (user-imported custom ringtones)
        let customURL = librarySoundsDirectoryURL.appendingPathComponent(soundName)
        if FileManager.default.fileExists(atPath: customURL.path) {
            return customURL
        }
        // 2. Check main app bundle
        let base = (soundName as NSString).deletingPathExtension
        return Bundle.main.url(forResource: base, withExtension: "caf")
    }

    private static func sanitizeFileName(_ input: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\?%*|\"<>:")
        let cleaned = input.components(separatedBy: invalid).joined(separator: "_").trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "自定义铃声_\(Int(Date().timeIntervalSince1970))" : String(cleaned.prefix(28))
    }
}
