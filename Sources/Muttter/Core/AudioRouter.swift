import CoreAudio
import AVFoundation
import Foundation

// 音频设备路由管理
// 自动检测 AirPods、USB 麦克风、内置麦克风
// 监听设备热插拔，合盖时提示
class AudioRouter {

    var onDeviceChanged: ((String) -> Void)?

    private(set) var currentDeviceName: String = "初始化中..."
    private var watchTimer: Timer?

    private let devicePriority = ["AirPods", "Headset", "RØDE", "RODE", "Microphone", "USB", "Built-in"]

    func startWatching() {
        // 立即检测一次
        updateCurrentDevice()

        // 每3秒轮询（捕获 AirPods 连接/断开）
        watchTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            self?.updateCurrentDevice()
        }

        // CoreAudio 通知（更即时）
        installAudioDeviceListener()
    }

    func stopWatching() {
        watchTimer?.invalidate()
        watchTimer = nil
    }

    // 获取最佳输入设备 ID
    func bestInputDevice() -> AudioDeviceID? {
        let devices = getAllInputDevices()
        mlog("[AudioRouter] input devices: \(devices.map { $0.name })")

        // 按优先级匹配
        for keyword in ["AirPods", "RØDE", "RODE", "External", "USB"] {
            if let device = devices.first(where: { $0.name.contains(keyword) }) {
                return device.id
            }
        }

        // 无外部设备，使用默认（系统选择）
        return nil
    }

    // MARK: - Private

    private func updateCurrentDevice() {
        let devices = getAllInputDevices()
        let bestName = devices.first?.name ?? "无麦克风"

        if bestName != currentDeviceName {
            currentDeviceName = bestName
            DispatchQueue.main.async {
                self.onDeviceChanged?(bestName)
            }
        }
    }

    private func getAllInputDevices() -> [(id: AudioDeviceID, name: String)] {
        var deviceIDs = [AudioDeviceID]()

        var propertySize: UInt32 = 0
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &propertySize)
        let count = Int(propertySize) / MemoryLayout<AudioDeviceID>.size
        deviceIDs = [AudioDeviceID](repeating: 0, count: count)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &propertySize, &deviceIDs)

        return deviceIDs.compactMap { deviceID -> (id: AudioDeviceID, name: String)? in
            // 检查是否有输入通道（AudioBufferList，非 UInt32）
            var inputAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreamConfiguration,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            var dataSize: UInt32 = 0
            AudioObjectGetPropertyDataSize(deviceID, &inputAddress, 0, nil, &dataSize)
            guard dataSize > 0 else { return nil }

            // 获取设备名称（通过 kAudioObjectPropertyName）
            var nameAddress = AudioObjectPropertyAddress(
                mSelector: kAudioObjectPropertyName,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var nameSize = UInt32(MemoryLayout<CFString>.size)
            var nameRef: CFString = "" as CFString
            let status = withUnsafeMutablePointer(to: &nameRef) {
                AudioObjectGetPropertyData(deviceID, &nameAddress, 0, nil, &nameSize,
                                           UnsafeMutableRawPointer($0))
            }
            guard status == noErr else { return nil }
            let name = nameRef as String
            guard !name.isEmpty else { return nil }
            return (id: deviceID, name: name)
        }
        .sorted { a, b in
            // AirPods 排在最前面
            let aPriority = devicePriority.firstIndex(where: { a.name.contains($0) }) ?? 99
            let bPriority = devicePriority.firstIndex(where: { b.name.contains($0) }) ?? 99
            return aPriority < bPriority
        }
    }

    private func installAudioDeviceListener() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main
        ) { [weak self] _, _ in
            self?.updateCurrentDevice()
        }
    }
}
