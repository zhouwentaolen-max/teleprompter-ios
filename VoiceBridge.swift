import Foundation
import Speech
import AVFoundation

final class VoiceBridge: NSObject {
    private let emit: (String) -> Void
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private(set) var listening = false
    private var lastSent = ""
    private var quickFails = 0
    private var restartPending = false

    init(emit: @escaping (String) -> Void) {
        self.emit = emit
    }

    private func jsString(_ s: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [s], options: []),
           let text = String(data: data, encoding: .utf8), text.count >= 2 {
            return String(text.dropFirst().dropLast())
        }
        return "\"\""
    }

    private func sendResult(_ raw: String) {
        let clean = raw.replacingOccurrences(of: " ", with: "")
                       .replacingOccurrences(of: "\n", with: "")
        guard !clean.isEmpty, clean != lastSent else { return }
        lastSent = clean
        emit("window.__onVoiceResult && window.__onVoiceResult(\(jsString(clean)))")
    }

    private func sendError(_ msg: String) {
        emit("window.__onVoiceError && window.__onVoiceError(\(jsString(msg)))")
    }

    func start() {
        guard !listening else { return }
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard status == .authorized else {
                    self.sendError("语音识别未授权：请到「设置 → 提词器」里允许语音识别")
                    return
                }
                AVAudioSession.sharedInstance().requestRecordPermission { ok in
                    DispatchQueue.main.async {
                        guard ok else {
                            self.sendError("麦克风未授权：请到「设置 → 提词器」里允许麦克风")
                            return
                        }
                        self.listening = true
                        self.lastSent = ""
                        self.quickFails = 0
                        self.beginSession()
                    }
                }
            }
        }
    }

    func stop() {
        listening = false
        teardownSession()
    }

    private func beginSession() {
        restartPending = false
        guard listening else { return }
        guard let recognizer = recognizer, recognizer.isAvailable else {
            sessionEnded(startedAt: Date())
            return
        }
        task?.cancel()
        task = nil

        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.record, mode: .measurement, options: [])
        try? session.setActive(true, options: .notifyOthersOnDeactivation)

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            req.requiresOnDeviceRecognition = true
        }
        request = req

        let startedAt = Date()
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            guard let self = self else { return }
            if let result = result {
                self.sendResult(result.bestTranscription.formattedString)
                if result.isFinal {
                    self.sessionEnded(startedAt: startedAt)
                }
            } else if error != nil {
                self.sessionEnded(startedAt: startedAt)
            }
        }

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.request?.append(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            sendError("麦克风启动失败")
        }
    }

    private func sessionEnded(startedAt: Date) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.teardownSession()
            guard self.listening, !self.restartPending else { return }
            if Date().timeIntervalSince(startedAt) < 2 {
                self.quickFails += 1
            } else {
                self.quickFails = 0
            }
            if self.quickFails >= 5 {
                self.listening = false
                self.sendError("语音识别连续失败，已停止；请检查网络后重试")
                return
            }
            self.restartPending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.beginSession()
            }
        }
    }

    private func teardownSession() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        request = nil
        task?.cancel()
        task = nil
    }
}
