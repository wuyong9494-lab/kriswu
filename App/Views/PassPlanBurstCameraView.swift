import AVFoundation
import PhotosUI
import SwiftUI
import UIKit

/// Continuous multi-shot camera & batch review view for 「数传计划 → 拍照识别」.
/// - Stays inside the capture session after each shot (NEVER auto-OCRs after 1 photo).
/// - Displays `"已拍 N 张"` counter and scrollable filmstrip with preview, delete, and retake.
/// - Tapping `"完成"` delivers all captured photos in exact capture order for batch recognition.
struct PassPlanBurstCameraView: View {
    var onFinish: ([UIImage]) -> Void
    @Environment(\.dismiss) private var dismiss

    @StateObject private var controller = BurstCameraController()
    @State private var capturedPhotos: [CapturedShot] = []
    @State private var previewingShot: CapturedShot? = nil
    @State private var retakingIndex: Int? = nil
    @State private var albumSelections: [PhotosPickerItem] = []
    @State private var shutterFlash = false
    @State private var focusReticle: CGPoint? = nil
    @State private var pinchStartZoom: CGFloat? = nil

    struct CapturedShot: Identifiable {
        let id = UUID()
        var image: UIImage
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if controller.isCameraAvailable {
                BurstCameraPreviewLayer(
                    session: controller.session,
                    onTapToFocus: { devicePoint, viewPoint in
                        controller.focus(at: devicePoint)
                        focusReticle = viewPoint
                        Haptics.select()
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 900_000_000)
                            if focusReticle == viewPoint {
                                withAnimation(.easeOut(duration: 0.2)) { focusReticle = nil }
                            }
                        }
                    }
                )
                .ignoresSafeArea()
                .opacity(shutterFlash ? 0.35 : 1.0)
                .animation(.easeOut(duration: 0.14), value: shutterFlash)
                .gesture(
                    MagnificationGesture()
                        .onChanged { scale in
                            if pinchStartZoom == nil { pinchStartZoom = controller.displayZoom }
                            if let start = pinchStartZoom {
                                controller.setDisplayZoom(start * scale)
                            }
                        }
                        .onEnded { _ in
                            pinchStartZoom = nil
                        }
                )

                if let pt = focusReticle {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.yellow, lineWidth: 2)
                        .frame(width: 70, height: 70)
                        .position(pt)
                        .allowsHitTesting(false)
                        .transition(.scale.combined(with: .opacity))
                }
            } else {
                cameraUnavailablePlaceholder
            }

            VStack(spacing: 0) {
                topBar
                Spacer()
                if controller.isCameraAvailable {
                    zoomStrip
                        .padding(.bottom, 8)
                }
                bottomDock
            }
        }
        .statusBarHidden(true)
        .onAppear {
            controller.start()
        }
        .onDisappear {
            controller.stop()
        }
        .onChange(of: albumSelections) { items in
            guard !items.isEmpty else { return }
            let picked = items
            albumSelections = []
            Task { @MainActor in
                for item in picked {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let img = UIImage(data: data) {
                        appendOrReplace(img)
                    }
                }
            }
        }
        .fullScreenCover(item: $previewingShot) { shot in
            shotPreviewModal(shot)
        }
    }

    @ViewBuilder
    private var burstAlbumPickerButton: some View {
        if #available(iOS 17.0, *) {
            PhotosPicker(
                selection: $albumSelections,
                maxSelectionCount: 12,
                selectionBehavior: .ordered,
                matching: .images
            ) {
                VStack(spacing: 4) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.title3)
                    Text("相册连选")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(.white)
                .frame(width: 72, height: 52)
                .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        } else {
            PhotosPicker(
                selection: $albumSelections,
                maxSelectionCount: 12,
                matching: .images
            ) {
                VStack(spacing: 4) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.title3)
                    Text("相册连选")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(.white)
                .frame(width: 72, height: 52)
                .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    private var zoomStrip: some View {
        HStack(spacing: 10) {
            ForEach(controller.zoomPresets, id: \.self) { preset in
                let active = abs(controller.displayZoom - preset) < 0.25
                Button {
                    Haptics.select()
                    controller.setDisplayZoom(preset)
                } label: {
                    Text(preset == 0.5 ? "0.5×" : "\(Int(preset))×")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(active ? .yellow : .white)
                        .frame(width: 38, height: 32)
                        .background(Color.black.opacity(active ? 0.72 : 0.45), in: Circle())
                        .overlay(Circle().strokeBorder(active ? Color.yellow.opacity(0.85) : Color.white.opacity(0.25), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Color.black.opacity(0.32), in: Capsule())
    }

    private var topBar: some View {
        VStack(spacing: 8) {
            HStack {
                Button("取消") {
                    dismiss()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.black.opacity(0.55), in: Capsule())
                .accessibilityIdentifier("passplan.burst.cancel")

                Spacer()

                HStack(spacing: 6) {
                    Circle()
                        .fill(capturedPhotos.isEmpty ? Color.white.opacity(0.5) : Color.green)
                        .frame(width: 7, height: 7)
                    Text("已拍 \(capturedPhotos.count) 张")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Color.black.opacity(0.65), in: Capsule())
                .accessibilityIdentifier("passplan.burst.count")

                Spacer()

                Button {
                    controller.toggleFlash()
                } label: {
                    Image(systemName: controller.flashOn ? "bolt.fill" : "bolt.slash")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(controller.flashOn ? .yellow : .white)
                        .frame(width: 36, height: 36)
                        .background(Color.black.opacity(0.55), in: Circle())
                }
                .disabled(!controller.isCameraAvailable)
                .accessibilityLabel(controller.flashOn ? "关闭闪光灯" : "打开闪光灯")
            }

            Text(
                retakingIndex != nil
                ? "正在重拍第 \((retakingIndex ?? 0) + 1) 张 · 拍完自动替换该张"
                : (capturedPhotos.isEmpty
                   ? "轻点画面对焦，建议用 2× 拉近横屏拍清表头与小字；拍完点右下角「完成」"
                   : "向下翻页继续拍数据行（自动沿用第 1 张表头）；拍齐后点右下角「完成」")
            )
            .font(.caption.weight(.medium))
            .foregroundStyle(.white.opacity(0.92))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.52), in: Capsule())
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private var bottomDock: some View {
        VStack(spacing: 12) {
            if !capturedPhotos.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(capturedPhotos.enumerated()), id: \.element.id) { idx, shot in
                            ZStack(alignment: .topTrailing) {
                                Button {
                                    previewingShot = shot
                                } label: {
                                    ZStack(alignment: .bottomLeading) {
                                        Image(uiImage: shot.image)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(width: 64, height: 82)
                                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                    .strokeBorder(
                                                        retakingIndex == idx ? Color.yellow : Color.white.opacity(0.6),
                                                        lineWidth: retakingIndex == idx ? 2.5 : 1
                                                    )
                                            )
                                        Text("#\(idx + 1)")
                                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 2)
                                            .background(Color.black.opacity(0.70), in: Capsule())
                                            .padding(4)
                                    }
                                }
                                .buttonStyle(.plain)

                                Button {
                                    withAnimation(DS.Motion.snappy) {
                                        if retakingIndex == idx { retakingIndex = nil }
                                        capturedPhotos.removeAll { $0.id == shot.id }
                                    }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 18))
                                        .foregroundStyle(.white, Color.black.opacity(0.75))
                                }
                                .offset(x: 6, y: -6)
                                .accessibilityLabel("删除第 \(idx + 1) 张")
                            }
                            .padding(.top, 6)
                            .padding(.trailing, 4)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .frame(height: 92)
            }

            HStack(alignment: .center) {
                burstAlbumPickerButton

                Spacer()

                Button {
                    triggerShutter()
                } label: {
                    ZStack {
                        Circle()
                            .strokeBorder(.white, lineWidth: 4)
                            .frame(width: 74, height: 74)
                        Circle()
                            .fill(controller.isCapturing ? Color.gray : Color.white)
                            .frame(width: 60, height: 60)
                    }
                }
                .disabled(!controller.isCameraAvailable || controller.isCapturing)
                .accessibilityLabel("拍摄一张")
                .accessibilityIdentifier("passplan.burst.shutter")

                Spacer()

                Button {
                    let ordered = capturedPhotos.map(\.image)
                    guard !ordered.isEmpty else { return }
                    dismiss()
                    onFinish(ordered)
                } label: {
                    VStack(spacing: 2) {
                        Text("完成")
                            .font(.subheadline.weight(.bold))
                        Text(capturedPhotos.isEmpty ? "待拍" : "识别 \(capturedPhotos.count) 张")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                    }
                    .foregroundStyle(capturedPhotos.isEmpty ? Color.white.opacity(0.45) : Color.white)
                    .frame(width: 82, height: 52)
                    .background(
                        capturedPhotos.isEmpty ? Color.white.opacity(0.12) : Color.blue,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                }
                .disabled(capturedPhotos.isEmpty)
                .accessibilityIdentifier("passplan.burst.done")
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 18)
        }
        .padding(.top, 10)
        .background(
            LinearGradient(
                colors: [Color.black.opacity(0.0), Color.black.opacity(0.86)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        )
    }

    private var cameraUnavailablePlaceholder: some View {
        VStack(spacing: 12) {
            Image(systemName: "camera.viewfinder")
                .font(.system(size: 46))
                .foregroundStyle(.white.opacity(0.75))
            Text(controller.unavailableMessage ?? "当前设备无可用后置相机")
                .font(.headline)
                .foregroundStyle(.white)
            Text("可点左下角「相册连选」按顺序添加多张数传计划图，再点右下角「完成」统一识别与智能去重。")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)
        }
    }

    private func shotPreviewModal(_ shot: CapturedShot) -> some View {
        let idx = capturedPhotos.firstIndex(where: { $0.id == shot.id })
        return ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 12) {
                HStack {
                    Button("关闭") { previewingShot = nil }
                        .foregroundStyle(.white)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(idx.map { "第 \($0 + 1) / \(capturedPhotos.count) 张" } ?? "预览")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button("删除", role: .destructive) {
                        capturedPhotos.removeAll { $0.id == shot.id }
                        previewingShot = nil
                    }
                    .font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)

                Spacer()
                Image(uiImage: shot.image)
                    .resizable()
                    .scaledToFit()
                    .padding(.horizontal, 8)
                Spacer()

                HStack(spacing: 14) {
                    if let idx {
                        Button {
                            retakingIndex = idx
                            previewingShot = nil
                        } label: {
                            Label("重拍这张", systemImage: "camera.rotate")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .foregroundStyle(.white)
                        }
                    }
                    Button {
                        previewingShot = nil
                    } label: {
                        Text("保留并返回连拍")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.blue, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .foregroundStyle(.white)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 20)
            }
        }
    }

    private func triggerShutter() {
        shutterFlash = true
        Haptics.tap()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { shutterFlash = false }
        controller.capturePhoto { image in
            guard let image else { return }
            appendOrReplace(image)
        }
    }

    private func appendOrReplace(_ image: UIImage) {
        if let idx = retakingIndex, capturedPhotos.indices.contains(idx) {
            capturedPhotos[idx] = CapturedShot(image: image)
            retakingIndex = nil
        } else {
            capturedPhotos.append(CapturedShot(image: image))
        }
    }
}

/// Serial-queue-owned AVCaptureSession wrapper with multi-lens auto-macro, Deep Fusion `.quality`,
/// tap-to-focus, optical zoom, and physical device orientation sync for crisp upright table shots.
private final class BurstCaptureSessionBox: @unchecked Sendable {
    let session = AVCaptureSession()
    let photoOutput = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "wumind.passplan.burstCamera")
    private var configured = false
    private var activeDevice: AVCaptureDevice?
    private var baseWideZoom: CGFloat = 1.0
    private var maxDisplayZoom: CGFloat = 5.0

    struct CameraCapabilities: Sendable {
        let presets: [CGFloat]
        let maxDisplayZoom: CGFloat
    }

    func configureAndStart(completion: @escaping @Sendable (Bool, CameraCapabilities?, String?) -> Void) {
        queue.async { [self] in
            if configured {
                if !session.isRunning { session.startRunning() }
                let caps = CameraCapabilities(presets: currentPresets(), maxDisplayZoom: maxDisplayZoom)
                completion(true, caps, nil)
                return
            }
            // 优先多摄虚拟设备（自动微距 + 光学 2×/3× 长焦），彻底解决单广角近拍电脑屏幕失焦的问题
            let discovery = AVCaptureDevice.DiscoverySession(
                deviceTypes: [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera],
                mediaType: .video,
                position: .back
            )
            guard let device = discovery.devices.first,
                  let input = try? AVCaptureDeviceInput(device: device) else {
                completion(false, nil, "无法打开后置摄像头")
                return
            }
            activeDevice = device

            session.beginConfiguration()
            session.sessionPreset = .photo
            if session.canAddInput(input) { session.addInput(input) }
            if session.canAddOutput(photoOutput) { session.addOutput(photoOutput) }
            // 开启最高画质优先（触发 iPhone Deep Fusion 与 Smart HDR 文字锐化）
            photoOutput.maxPhotoQualityPrioritization = .quality
            if let bestDimensions = device.activeFormat.supportedMaxPhotoDimensions
                .max(by: { Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height) }) {
                photoOutput.maxPhotoDimensions = bestDimensions
            }
            session.commitConfiguration()

            // 多摄包含超广角时，zoom=1.0 是 0.5× 超广角，首个切换倍率（通常 2.0）才是主摄 1×
            if device.isVirtualDevice,
               device.constituentDevices.contains(where: { $0.deviceType == .builtInUltraWideCamera }),
               let switchFactor = device.virtualDeviceSwitchOverVideoZoomFactors.first?.doubleValue,
               switchFactor > 1.0 {
                baseWideZoom = CGFloat(switchFactor)
            } else {
                baseWideZoom = 1.0
            }
            let maxHardware = min(device.activeFormat.videoMaxZoomFactor, baseWideZoom * 6.0)
            maxDisplayZoom = max(2.0, maxHardware / baseWideZoom)

            try? device.lockForConfiguration()
            device.videoZoomFactor = min(max(baseWideZoom, device.minAvailableVideoZoomFactor), device.activeFormat.videoMaxZoomFactor)
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            if device.isAutoFocusRangeRestrictionSupported {
                device.autoFocusRangeRestriction = .near
            }
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            device.isSubjectAreaChangeMonitoringEnabled = true
            device.unlockForConfiguration()

            configured = true
            session.startRunning()
            let caps = CameraCapabilities(presets: currentPresets(), maxDisplayZoom: maxDisplayZoom)
            completion(true, caps, nil)
        }
    }

    private func currentPresets() -> [CGFloat] {
        var list: [CGFloat] = []
        if baseWideZoom > 1.0 { list.append(0.5) }
        list.append(1.0)
        if maxDisplayZoom >= 2.0 { list.append(2.0) }
        if maxDisplayZoom >= 3.0 { list.append(3.0) }
        return list
    }

    func setDisplayZoom(_ displayZoom: CGFloat) {
        queue.async { [self] in
            guard let device = activeDevice else { return }
            let minZoom: CGFloat = baseWideZoom > 1.0 ? 0.5 : 1.0
            let clampedDisplay = min(max(displayZoom, minZoom), maxDisplayZoom)
            let target = min(max(clampedDisplay * baseWideZoom, device.minAvailableVideoZoomFactor),
                             device.activeFormat.videoMaxZoomFactor)
            try? device.lockForConfiguration()
            device.videoZoomFactor = target
            device.unlockForConfiguration()
        }
    }

    func focus(at devicePoint: CGPoint) {
        queue.async { [self] in
            guard let device = activeDevice else { return }
            try? device.lockForConfiguration()
            if device.isFocusPointOfInterestSupported {
                device.focusPointOfInterest = devicePoint
                if device.isFocusModeSupported(.continuousAutoFocus) {
                    device.focusMode = .continuousAutoFocus
                } else if device.isFocusModeSupported(.autoFocus) {
                    device.focusMode = .autoFocus
                }
            }
            if device.isExposurePointOfInterestSupported {
                device.exposurePointOfInterest = devicePoint
                if device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
            }
            device.unlockForConfiguration()
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning {
                session.stopRunning()
            }
        }
    }

    private final class DelegateBox: @unchecked Sendable {
        let delegate: AVCapturePhotoCaptureDelegate
        init(_ delegate: AVCapturePhotoCaptureDelegate) { self.delegate = delegate }
    }

    func capture(flashOn: Bool, rotationDegrees: CGFloat, delegate: AVCapturePhotoCaptureDelegate) {
        let box = DelegateBox(delegate)
        queue.async { [self] in
            // 拍照瞬间把手机真实横/竖屏方向写入连接，根治横屏拍电脑宽表被存成 90° 侧躺图的问题
            if let connection = photoOutput.connection(with: .video) {
                if #available(iOS 17.0, *) {
                    if connection.isVideoRotationAngleSupported(rotationDegrees) {
                        connection.videoRotationAngle = rotationDegrees
                    }
                } else {
                    let legacyOrientation: AVCaptureVideoOrientation
                    switch Int(rotationDegrees) {
                    case 0: legacyOrientation = .landscapeRight
                    case 180: legacyOrientation = .landscapeLeft
                    case 270: legacyOrientation = .portraitUpsideDown
                    default: legacyOrientation = .portrait
                    }
                    if connection.isVideoOrientationSupported {
                        connection.videoOrientation = legacyOrientation
                    }
                }
            }
            let settings = AVCapturePhotoSettings()
            settings.photoQualityPrioritization = .quality
            settings.maxPhotoDimensions = photoOutput.maxPhotoDimensions
            if photoOutput.supportedFlashModes.contains(flashOn ? .on : .off) {
                settings.flashMode = flashOn ? .on : .off
            }
            photoOutput.capturePhoto(with: settings, delegate: box.delegate)
        }
    }
}

@MainActor
private final class BurstCameraController: NSObject, ObservableObject {
    @Published var isCameraAvailable = false
    @Published var isCapturing = false
    @Published var flashOn = false
    @Published var unavailableMessage: String? = nil
    @Published var displayZoom: CGFloat = 1.0
    @Published var zoomPresets: [CGFloat] = [1.0, 2.0]

    private let box = BurstCaptureSessionBox()
    var session: AVCaptureSession { box.session }
    private var onCaptureCompletion: ((UIImage?) -> Void)?
    private var lastValidOrientation: UIDeviceOrientation = .portrait
    private var orientationObserver: NSObjectProtocol?
    private var minDisplayZoom: CGFloat = 1.0
    private var maxDisplayZoom: CGFloat = 5.0

    func start() {
        #if targetEnvironment(simulator)
        isCameraAvailable = false
        unavailableMessage = "模拟器无实体相机，请使用「相册连选」测试多张连续识别"
        return
        #else
        if orientationObserver == nil {
            UIDevice.current.beginGeneratingDeviceOrientationNotifications()
            updateOrientation()
            orientationObserver = NotificationCenter.default.addObserver(
                forName: UIDevice.orientationDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.updateOrientation()
                }
            }
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            startBox()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                Task { @MainActor [weak self] in
                    if granted {
                        self?.startBox()
                    } else {
                        self?.isCameraAvailable = false
                        self?.unavailableMessage = "尚未开启相机权限，请在系统设置中允许访问相机"
                    }
                }
            }
        default:
            isCameraAvailable = false
            unavailableMessage = "相机权限已关闭，请在系统设置中开启或使用「相册连选」"
        }
        #endif
    }

    private func updateOrientation() {
        let current = UIDevice.current.orientation
        if current == .portrait || current == .portraitUpsideDown || current == .landscapeLeft || current == .landscapeRight {
            lastValidOrientation = current
        }
    }

    private var captureRotationDegrees: CGFloat {
        updateOrientation()
        switch lastValidOrientation {
        case .landscapeLeft: return 0
        case .landscapeRight: return 180
        case .portraitUpsideDown: return 270
        default: return 90
        }
    }

    private func startBox() {
        box.configureAndStart { [weak self] ok, caps, err in
            Task { @MainActor [weak self] in
                self?.isCameraAvailable = ok
                self?.unavailableMessage = err
                if let caps {
                    self?.zoomPresets = caps.presets
                    self?.minDisplayZoom = caps.presets.first ?? 1.0
                    self?.maxDisplayZoom = caps.maxDisplayZoom
                    self?.displayZoom = 1.0
                }
            }
        }
    }

    func stop() {
        if let observer = orientationObserver {
            NotificationCenter.default.removeObserver(observer)
            orientationObserver = nil
            UIDevice.current.endGeneratingDeviceOrientationNotifications()
        }
        box.stop()
    }

    func toggleFlash() {
        flashOn.toggle()
    }

    func setDisplayZoom(_ zoom: CGFloat) {
        let clamped = min(max(zoom, minDisplayZoom), maxDisplayZoom)
        displayZoom = clamped
        box.setDisplayZoom(clamped)
    }

    func focus(at devicePoint: CGPoint) {
        box.focus(at: devicePoint)
    }

    func capturePhoto(completion: @escaping (UIImage?) -> Void) {
        guard isCameraAvailable, !isCapturing else { return }
        isCapturing = true
        onCaptureCompletion = completion
        box.capture(flashOn: flashOn, rotationDegrees: captureRotationDegrees, delegate: self)
    }
}

extension BurstCameraController: AVCapturePhotoCaptureDelegate {
    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = photo.fileDataRepresentation()
        Task { @MainActor [weak self] in
            self?.isCapturing = false
            let cb = self?.onCaptureCompletion
            self?.onCaptureCompletion = nil
            cb?(data.flatMap(UIImage.init(data:)))
        }
    }
}

private struct BurstCameraPreviewLayer: UIViewRepresentable {
    let session: AVCaptureSession
    var onTapToFocus: (CGPoint, CGPoint) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onTapToFocus: onTapToFocus)
    }

    func makeUIView(context: Context) -> PreviewContainerView {
        let view = PreviewContainerView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ uiView: PreviewContainerView, context: Context) {
        context.coordinator.onTapToFocus = onTapToFocus
        if uiView.previewLayer.session !== session {
            uiView.previewLayer.session = session
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var onTapToFocus: (CGPoint, CGPoint) -> Void
        init(onTapToFocus: @escaping (CGPoint, CGPoint) -> Void) {
            self.onTapToFocus = onTapToFocus
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard let view = recognizer.view as? PreviewContainerView else { return }
            let viewPoint = recognizer.location(in: view)
            let devicePoint = view.previewLayer.captureDevicePointConverted(fromLayerPoint: viewPoint)
            onTapToFocus(devicePoint, viewPoint)
        }
    }

    final class PreviewContainerView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}
