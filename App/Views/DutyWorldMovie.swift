import SwiftUI
import UniformTypeIdentifiers
import AVFoundation
import CoreText

private struct DutyWorldDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.mpeg4Movie] }
    let bytes: Data
    init(bytes: Data) { self.bytes = bytes }
    init(configuration:ReadConfiguration) throws { bytes = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration:WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents:bytes) }
}

@MainActor
struct DutyWorldMovieView: View {
    let track: DutyGlobe.Track
    let date: Date
    let replay: DutyOrbitReplay?
    @ObservedObject private var account = AppAccountManager.shared
    @State private var document: DutyWorldDocument?
    @State private var saving = false
    @State private var status: String?
    @State private var generating = false
    @State private var work: Task<Void,Never>?
    @Environment(\.scenePhase) private var phase

    private var range: ClosedRange<Date>? {
        let interval = replay.map { $0.window.start...$0.window.end }
        return DutyWorldNavigation.videoSpan(track:track,at:date,range:interval)
    }

    var body: some View {
        List {
            if let span = range {
                Section {
                    LabeledContent("主星",value:track.name)
                    Text(DutySTK.stamp(span.lowerBound))
                    Text(DutySTK.stamp(span.upperBound))
                } header: { Text("导出时段 · UTC") } footer: {
                    Text(replay == nil ? "取当前时刻前后各 5 分钟内的连续星历，遇到缺口停止。"
                         : "跟随当前回放区间，按原始轨迹重算每帧所需指向。")
                }
                Section {
                    if generating {
                        ProgressView("正在本机生成")
                        Button("取消",role:.cancel) { cancel() }
                    } else if account.isExternalRestricted || AppStore.isDemo {
                        Label("当前模式不可导出",systemImage:"lock")
                    } else {
                        Button { generate(span) } label: {
                            Label("生成并保存视频",systemImage:"square.and.arrow.up")
                        }.accessibilityIdentifier("duty.world.movie.save")
                    }
                    if let status { Text(status).foregroundStyle(.secondary) }
                } header: { Text("二维星下点轨迹 · MP4") } footer: {
                    Text("8 秒静音示意视频，按时间正序展示。仅包含相对轨迹、时间、高度和可用的成像几何，不包含人员、星名、底图或绝对经纬度。星历信息仍可能敏感，仅限获准后保存。")
                }
            } else {
                Label("当前时刻无连续可导出的星历。请尝试其他时刻。",systemImage:"exclamationmark.triangle")
            }
        }
        .appList()
        .navigationTitle("导出回放")
        .navigationBarTitleDisplayMode(.inline)
        .privacySensitive()
        .fileExporter(isPresented:$saving,document:document,contentType:.mpeg4Movie,
                      defaultFilename:"Orbit-UTC.mp4") { result in
            document = nil
            switch result {
            case .success: status = "视频已保存"
            case .failure: status = "未保存，请核对存储空间和文件权限。"
            }
        }
        .onChange(of:phase) { if $0 == .background && !saving { cancel() } }
        .onChange(of:account.isExternalRestricted) { if $0 { cancel() } }
        .onDisappear { if !saving { cancel() } }
    }

    private func cancel() {
        work?.cancel()
        generating = false
        saving = false
        document = nil
    }

    private func generate(_ span: ClosedRange<Date>) {
        guard !generating, !account.isExternalRestricted, !AppStore.isDemo else { return }
        generating = true
        status = nil
        let input = track
        let row = replay?.candidate
        work = Task {
            let render = Task.detached(priority:.utility) {
                let clip = try DutyWorldClip(track:input,range:span,candidate:row)
                return try await DutyWorldEncoder.encode(clip)
            }
            defer { if !Task.isCancelled { generating = false } }
            do {
                let movie = try await withTaskCancellationHandler(operation:{ try await render.value },
                                                                 onCancel:{ render.cancel() })
                guard !Task.isCancelled, !account.isExternalRestricted, !AppStore.isDemo else { return }
                document = DutyWorldDocument(bytes:movie)
                saving = true
            } catch let failure as DutyImaging.Issue {
                if !Task.isCancelled { status = failure.localizedDescription }
            } catch {
                if !Task.isCancelled { status = "编码失败，请检查可用存储空间，或稍后重试。" }
            }
        }
    }
}

private enum DutyWorldEncoder {
    private static let width = 960
    private static let height = 640
    private static let fps: Int32 = 18
    private static let failed = DutyImaging.Issue("设备无法完成视频编码，请检查存储空间后重试。")

    static func encode(_ clip: DutyWorldClip) async throws -> Data {
        try Task.checkCancellation()
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try files.createDirectory(at:folder,withIntermediateDirectories:false,
                                  attributes:[.protectionKey:FileProtectionType.complete])
        defer { try? files.removeItem(at:folder) }
        let url = folder.appendingPathComponent("orbit.mp4")
        let writer = try AVAssetWriter(outputURL:url,fileType:.mp4)
        let settings: [String:Any] = [AVVideoCodecKey:AVVideoCodecType.h264, AVVideoWidthKey:width,
                                      AVVideoHeightKey:height,AVVideoCompressionPropertiesKey:[AVVideoAverageBitRateKey:2_000_000]]
        let input = AVAssetWriterInput(mediaType:.video,outputSettings:settings)
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else { throw failed }
        let attributes: [String:Any] = [kCVPixelBufferWidthKey as String:width,kCVPixelBufferHeightKey as String:height,
                                        kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,
                                        kCVPixelBufferCGBitmapContextCompatibilityKey as String:true]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:attributes)
        writer.add(input)
        guard writer.startWriting() else { throw failed }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime:.zero)
        guard let pool = adaptor.pixelBufferPool else { throw failed }
        for i in clip.frames.indices {
            try Task.checkCancellation()
            var waits = 0
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing, waits < 500 else { throw failed }
                waits += 1
                try await Task.sleep(nanoseconds:10_000_000)
            }
            try autoreleasepool {
                var optional: CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(nil,pool,&optional) == kCVReturnSuccess,
                      let buffer = optional else { throw failed }
                try draw(clip,i,in:buffer)
                let instant = CMTime(value:Int64(i),timescale:fps)
                guard adaptor.append(buffer,withPresentationTime:instant) else { throw failed }
            }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime:CMTime(value:Int64(clip.frames.count),timescale:fps))
        await writer.finishWriting()
        try Task.checkCancellation()
        guard writer.status == .completed else { throw failed }
        return try Data(contentsOf:url)
    }

    private static func draw(_ clip: DutyWorldClip, _ index: Int, in buffer: CVPixelBuffer) throws {
        guard CVPixelBufferLockBaseAddress(buffer,[]) == kCVReturnSuccess else { throw failed }
        defer { CVPixelBufferUnlockBaseAddress(buffer,[]) }
        let bitmap = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let g = CGContext(data:CVPixelBufferGetBaseAddress(buffer),width:width,height:height,
                                bitsPerComponent:8,bytesPerRow:CVPixelBufferGetBytesPerRow(buffer),
                                space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:bitmap) else { throw failed }
        let frame = clip.frames[index]
        let teal = CGColor(red:0.22,green:0.91,blue:0.8,alpha:1)
        let dim = CGColor(red:0.59,green:0.75,blue:0.97,alpha:1)
        let white = CGColor(gray:1,alpha:1)
        let gold = CGColor(red:1,green:0.72,blue:0.29,alpha:1)
        let mid = CGPoint(x:304,y:316)
        func pixel(_ p: DutyWorldClip.XY) -> CGPoint {
            CGPoint(x:mid.x + CGFloat(p.x/clip.scaleKM*240), y:mid.y + CGFloat(p.y/clip.scaleKM*240))
        }
        func dot(_ p: CGPoint, _ color: CGColor, _ r: CGFloat) {
            g.setFillColor(color)
            g.fillEllipse(in:CGRect(x:p.x-r,y:p.y-r,width:2*r,height:2*r))
        }
        func line(_ points: [CGPoint], _ color: CGColor, _ thickness: CGFloat, fill: Bool = false) {
            guard points.count > 1 else { return }
            g.beginPath()
            g.addLines(between:points)
            g.setStrokeColor(color)
            g.setLineWidth(thickness)
            if fill {
                g.closePath()
                g.setFillColor(color.copy(alpha:0.22) ?? color)
                g.drawPath(using:.fillStroke)
            } else { g.strokePath() }
        }
        func label(_ string: String,_ x: CGFloat,_ y: CGFloat,_ size: CGFloat,_ color: CGColor) {
            let font = CTFontCreateWithName("PingFangSC-Medium" as CFString,size,nil)
            let key = NSAttributedString.Key(kCTFontAttributeName as String)
            let ink = NSAttributedString.Key(kCTForegroundColorAttributeName as String)
            let text = NSAttributedString(string:string,attributes:[key:font,ink:color])
            g.textPosition = CGPoint(x:x,y:y)
            CTLineDraw(CTLineCreateWithAttributedString(text as CFAttributedString),g)
        }
        g.setFillColor(CGColor(red:0.024,green:0.06,blue:0.12,alpha:1))
        g.fill(CGRect(x:0,y:0,width:CGFloat(width),height:CGFloat(height)))
        let grid = CGColor(gray:1,alpha:0.13)
        for i in -4...4 {
            let offset = CGFloat(i * 60)
            let x = mid.x + offset, y = mid.y + offset
            line([CGPoint(x:x,y:76),CGPoint(x:x,y:556)],grid,1)
            line([CGPoint(x:64,y:y),CGPoint(x:544,y:y)],grid,1)
        }
        label("N",mid.x-8,570,18,dim)
        label("E",559,mid.y-7,18,dim)
        label(String(format:"每格 %.2f km · 局部切平面投影",clip.scaleKM/4),64,30,17,dim)
        line(clip.frames.map { pixel($0.point) },dim,2)
        line(clip.frames.prefix(index+1).map { pixel($0.point) },teal,4)
        line(clip.outline.map(pixel),gold,2)
        line(frame.coverage.map(pixel),teal,3,fill:true)
        let p = pixel(frame.point)
        if clip.hasTarget {
            line([mid,p],gold,1.5)
            dot(mid,gold,7)
        }
        dot(p,teal,10)
        dot(p,white,5)
        label(clip.hasTarget ? "成像几何回放" : "星下点回放",605,548,34,white)
        label("轨道推演  /  UTC",605,496,19,teal)
        label(String(DutySTK.stamp(frame.date).prefix(23)),605,456,21,white)
        label("轨道高度",605,365,19,dim)
        label(String(format:"%.2f km",frame.altitude),605,310,35,white)
        if clip.hasTarget {
            label("目标所需指向",605,237,19,dim)
            label(frame.look ?? "无有效指向解",605,195,20,white)
        }
        label("星下点",635,122,18,dim)
        dot(CGPoint(x:612,y:129),teal,6)
        if clip.hasTarget {
            label(clip.outline.isEmpty ? "目标" : "目标与理论条带",774,122,18,dim)
            dot(CGPoint(x:752,y:129),gold,6)
        }
        let progress = CGFloat(index)/CGFloat(clip.frames.count-1)
        line([CGPoint(x:605,y:77),CGPoint(x:920,y:77)],grid,6)
        line([CGPoint(x:605,y:77),CGPoint(x:605+315*progress,y:77)],teal,6)
    }
}
