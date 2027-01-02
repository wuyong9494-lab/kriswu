import SwiftUI
import SceneKit
import UniformTypeIdentifiers
import simd

@MainActor
struct DutyWorldTerrainControls: View {
    @Binding var layers: DutyOrbitLayers
    let locate: (DutyGlobe.Point) -> Void
    @State private var choosing = false
    @State private var reading = false
    @State private var problem: String?
    @State private var job: Task<Void,Never>?

    var body: some View {
        Section {
            if let terrain = layers.terrain {
                if DutyGlobeCanvas.hasGPU {
                    NavigationLink {
                        DutyWorldRelief(terrain:terrain)
                    } label: {
                        Label("查看三维地形", systemImage:"mountain.2")
                    }.accessibilityIdentifier("duty.world.terrain.view")
                }
                Toggle("显示网格边界", isOn:$layers.showTerrain)
                Button("定位到网格中心") { locate(terrain.center) }
                Button("移除网格", role:.destructive) { layers.terrain = nil }.disabled(reading)
            }
            if reading {
                ProgressView("解析高程网格")
            } else {
                Button { choosing = true } label: {
                    Label(layers.terrain == nil ? "载入本地高程网格" : "更换高程网格", systemImage:"square.and.arrow.down")
                }.accessibilityIdentifier("duty.world.terrain.import")
            }
            if let problem { Text(problem).foregroundStyle(.orange) }
        } header: { Text("地形") } footer: {
            Text("EPSG:4979 椭球高 JSON 网格，最多 4 MB。仅本次使用，成像分析可沿用网格。")
        }
        .fileImporter(isPresented:$choosing, allowedContentTypes:[.json]) { result in
            guard case .success(let url) = result else {
                problem = "无法读取网格，请确认文件已下载。"
                return
            }
            read(url)
        }
        .onDisappear { job?.cancel(); reading = false }
    }

    private func read(_ url: URL) {
        guard !AppStore.isDemo, !AppAccountManager.shared.isExternalRestricted else { return }
        reading = true
        problem = nil
        job = Task {
            defer { if !Task.isCancelled { reading = false } }
            let loader = Task.detached(priority:.userInitiated) {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let handle = try FileHandle(forReadingFrom:url)
                defer { try? handle.close() }
                let bytes = try handle.read(upToCount:DutyImagingElevation.maxBytes+1) ?? Data()
                let grid = try DutyImagingElevation(data:bytes)
                return try DutyWorldTerrain(grid:grid)
            }
            do {
                let terrain = try await withTaskCancellationHandler(operation: {
                    try await loader.value
                }, onCancel: { loader.cancel() })
                guard !Task.isCancelled, !AppStore.isDemo, !AppAccountManager.shared.isExternalRestricted else { return }
                layers.terrain = terrain
                layers.showTerrain = true
            } catch let error as DutyImaging.Issue {
                if !Task.isCancelled { problem = error.localizedDescription }
            } catch {
                if !Task.isCancelled { problem = "无法载入，请检查文件是否完整。" }
            }
        }
    }
}

@MainActor
private struct DutyWorldRelief: View {
    let terrain: DutyWorldTerrain
    @State private var reset = UUID()

    var body: some View {
        VStack(spacing:18) {
            DutyWorldMesh(terrain:terrain)
                .id(reset)
                .background(Color(red:0.015, green:0.04, blue:0.105))
                .clipShape(RoundedRectangle(cornerRadius:22))
                .overlay(alignment:.topLeading) {
                    Text("北 ↑   东 →").font(.caption.weight(.medium)).foregroundStyle(.white).padding()
                }
                .overlay(alignment:.bottomTrailing) {
                    Button { reset = UUID() } label: {
                        Image(systemName:"arrow.counterclockwise").padding().background(.thinMaterial, in:Circle())
                    }.padding().accessibilityLabel("恢复北向")
                }
            HStack {
                Text(String(format:"%.1f m",terrain.low))
                LinearGradient(colors:[.blue,.mint,.yellow],startPoint:.leading,endPoint:.trailing)
                    .frame(height:6).clipShape(Capsule())
                Text(String(format:"%.1f m",terrain.high))
            }.font(.callout.monospacedDigit())
            Text("WGS84 椭球高 · \(terrain.grid.rows) × \(terrain.grid.columns) 节点" +
                 (terrain.subsampled ? " · 抽样显示" : ""))
                .font(.subheadline)
            Text("拖动旋转，双指缩放。初始北向上，局部坐标等比例，颜色按显示节点的高程分布着色。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
        .navigationTitle("本地地形")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct DutyWorldMesh: UIViewRepresentable {
    let terrain: DutyWorldTerrain

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        let scene = SCNScene()
        view.scene = scene
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        let v = terrain.vertices
        let indices = terrain.triangles
        var normals = Array(repeating:SIMD3<Float>.zero, count:v.count)
        for i in stride(from:0,to:indices.count,by:3) {
            let a = Int(indices[i]), b = Int(indices[i+1]), c = Int(indices[i+2])
            let normal = simd_cross(v[b]-v[a], v[c]-v[a])
            normals[a] += normal
            normals[b] += normal
            normals[c] += normal
        }
        var colors = [SIMD4<Float>]()
        let blue = SIMD4<Float>(0.03,0.31,0.9,1)
        let mint = SIMD4<Float>(0.25,0.9,0.77,1)
        let amber = SIMD4<Float>(1,0.85,0.26,1)
        for h in terrain.heights {
            if h < 0.5 { colors.append(blue + (mint-blue)*(h*2)) }
            else { colors.append(mint + (amber-mint)*(h*2-1)) }
        }
        let vertices = SCNGeometrySource(vertices:v.map { SCNVector3($0.x,$0.y,$0.z) })
        let directions = SCNGeometrySource(normals:normals.map {
            let n = simd_length_squared($0) > 0 ? simd_normalize($0) : SIMD3<Float>(0,1,0)
            return SCNVector3(n.x,n.y,n.z)
        })
        let pigments = SCNGeometrySource(data:colors.withUnsafeBytes { Data($0) }, semantic:.color,
                                         vectorCount:v.count, usesFloatComponents:true, componentsPerVector:4,
                                         bytesPerComponent:4, dataOffset:0, dataStride:MemoryLayout<SIMD4<Float>>.stride)
        let faces = SCNGeometryElement(indices:indices, primitiveType:.triangles)
        let mesh = SCNGeometry(sources:[vertices,directions,pigments],elements:[faces])
        let material = SCNMaterial()
        material.lightingModel = .lambert
        material.isDoubleSided = true
        material.diffuse.contents = UIColor.white
        mesh.materials = [material]
        scene.rootNode.addChildNode(SCNNode(geometry:mesh))
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.zNear = 0.01
        camera.position = SCNVector3(0,1.8,2.2)
        camera.look(at:SCNVector3Zero)
        scene.rootNode.addChildNode(camera)
        view.pointOfView = camera
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        return view
    }
    func updateUIView(_ view: SCNView, context: Context) {}
}
