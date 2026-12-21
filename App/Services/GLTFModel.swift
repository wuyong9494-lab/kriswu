import SceneKit
import UIKit
import ImageIO
import ObjectiveC
import simd

/// 读 glTF 2.0 的 3D 模型（.glb，或 .gltf 加旁边的 .bin、贴图），做成 SceneKit 的节点。
/// 只做乱斗用到的：三角形网格、法线、贴图坐标、底色贴图、骨骼蒙皮、骨骼动画（位置、旋转、缩放；线性或阶梯插值）。
/// 网格、贴图、动画读一次大家共用；每次 instantiate() 做一套新的节点、骨骼和材质（几个人用同一个角色互不影响）。
/// 动画不交给 SceneKit 播：每帧按时间自己算出每根骨骼的姿势摆上去，这样走路和出手能上下半身分开混着放
final class GLTFModel: @unchecked Sendable {
    enum LoadError: Error { case unreadable, badFormat, offMain }

    struct Container: @unchecked Sendable {
        let data: Data
        let json: [String: Any]
        let binaryRange: Range<Data.Index>?
        let predecodedImages: [String: CGImage]

        init(data: Data, json: [String: Any], binaryRange: Range<Data.Index>?,
             predecodedImages: [String: CGImage] = [:]) {
            self.data = data
            self.json = json
            self.binaryRange = binaryRange
            self.predecodedImages = predecodedImages
        }

        var binary: Data? { binaryRange.map { data.subdata(in: $0) } }
    }

    /// Thread-safe background image pre-decoding & downscaling for embedded GLB textures.
    /// Runs on a detached task so SceneKit MainActor initialization never blocks on ImageIO/PNG decode.
    static func predecodeEmbeddedImages(data: Data, json: [String: Any], binaryRange: Range<Data.Index>?,
                                        maxTexture: CGFloat, physicallyBased: Bool = true) -> [String: CGImage] {
        guard let binaryRange else { return [:] }
        let binary = data.subdata(in: binaryRange)
        let bufferViews = json["bufferViews"] as? [[String: Any]] ?? []
        let images = json["images"] as? [[String: Any]] ?? []
        let textures = json["textures"] as? [[String: Any]] ?? []
        let materials = json["materials"] as? [[String: Any]] ?? []
        guard !images.isEmpty else { return [:] }

        var requests: [(Int, Bool)] = []
        var seen = Set<String>()
        func addRequest(_ texRef: Any?, ignoringAlpha: Bool) {
            guard let ref = texRef as? [String: Any],
                  let texIdx = ref["index"] as? Int, textures.indices.contains(texIdx),
                  let srcIdx = textures[texIdx]["source"] as? Int, images.indices.contains(srcIdx) else { return }
            let key = "\(srcIdx):\(ignoringAlpha)"
            if seen.insert(key).inserted { requests.append((srcIdx, ignoringAlpha)) }
        }
        for mat in materials {
            let pbr = mat["pbrMetallicRoughness"] as? [String: Any] ?? [:]
            let alphaStr = mat["alphaMode"] as? String ?? "OPAQUE"
            let cutoff = mat["alphaCutoff"] as? Double ?? 0.5
            let ignoresAlpha = alphaStr == "OPAQUE" || (alphaStr == "MASK" && cutoff == 0)
            addRequest(pbr["baseColorTexture"], ignoringAlpha: ignoresAlpha)
            if physicallyBased {
                addRequest(pbr["metallicRoughnessTexture"], ignoringAlpha: true)
                addRequest(mat["normalTexture"], ignoringAlpha: true)
                addRequest(mat["occlusionTexture"], ignoringAlpha: true)
                addRequest(mat["emissiveTexture"], ignoringAlpha: true)
            }
            if let extras = mat["extras"] as? [String: Any] {
                addRequest(extras["sf3Lightmap"], ignoringAlpha: true)
            }
        }

        func downscale(_ cg: CGImage, to limit: CGFloat) -> CGImage {
            let w = CGFloat(cg.width), h = CGFloat(cg.height)
            guard max(w, h) > limit, limit >= 1 else { return cg }
            let factor = limit / max(w, h)
            let tw = max(1, Int((w * factor).rounded()))
            let th = max(1, Int((h * factor).rounded()))
            let space = cg.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            let alphaInfo: CGImageAlphaInfo = (cg.alphaInfo == .none || cg.alphaInfo == .noneSkipLast || cg.alphaInfo == .noneSkipFirst)
                ? .noneSkipLast : .premultipliedLast
            let bitmap = CGBitmapInfo(rawValue: alphaInfo.rawValue).union(.byteOrder32Big)
            guard let ctx = CGContext(data: nil, width: tw, height: th, bitsPerComponent: 8,
                                      bytesPerRow: tw * 4, space: space, bitmapInfo: bitmap.rawValue) else { return cg }
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: tw, height: th))
            return ctx.makeImage() ?? cg
        }

        var output: [String: CGImage] = [:]
        output.reserveCapacity(requests.count)
        let decodeOpts = [kCGImageSourceShouldCache: false] as CFDictionary
        let thumbOpts = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, Int(maxTexture.rounded()))
        ] as CFDictionary

        for (idx, ignoringAlpha) in requests {
            let def = images[idx]
            guard def["uri"] == nil,
                  let bvIdx = def["bufferView"] as? Int, bufferViews.indices.contains(bvIdx) else { continue }
            let bv = bufferViews[bvIdx]
            let bufIdx = bv["buffer"] as? Int ?? 0
            guard bufIdx == 0,
                  let length = bv["byteLength"] as? Int, length > 0 else { continue }
            let offset = bv["byteOffset"] as? Int ?? 0
            guard offset >= 0, offset + length <= binary.count else { continue }
            let imgData = binary.subdata(in: offset..<(offset + length))
            let key = "\(idx):\(ignoringAlpha)"
            if ignoringAlpha && ArenaOpaquePNG.isPNG(imgData) {
                guard let pixels = ArenaOpaquePNG.decode(imgData),
                      let space = CGColorSpace(name: CGColorSpace.sRGB),
                      let provider = CGDataProvider(data: pixels.rgba as CFData) else { continue }
                let bitmap = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue).union(.byteOrder32Big)
                if let cg = CGImage(width: pixels.width, height: pixels.height,
                                    bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: pixels.width * 4,
                                    space: space, bitmapInfo: bitmap, provider: provider, decode: nil,
                                    shouldInterpolate: true, intent: .defaultIntent) {
                    output[key] = downscale(cg, to: maxTexture)
                }
            } else if let source = CGImageSourceCreateWithData(imgData as CFData, decodeOpts),
                      CGImageSourceGetCount(source) == 1 {
                if ignoringAlpha {
                    if let cg = CGImageSourceCreateImageAtIndex(source, 0, decodeOpts),
                       cg.width > 0, cg.height > 0, cg.bitsPerComponent == 8,
                       !cg.bitmapInfo.contains(.floatComponents),
                       let space = cg.colorSpace, space.model == .rgb,
                       (cg.alphaInfo == .none || cg.alphaInfo == .noneSkipFirst || cg.alphaInfo == .noneSkipLast) {
                        output[key] = downscale(cg, to: maxTexture)
                    }
                } else if let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts) {
                    output[key] = thumb
                }
            }
        }
        return output
    }

    /// 一段动画。采样在 BoneSampler 里，那边有测试，不走 simd_slerp
    struct Clip {
        let name: String
        let duration: Float
        let channels: [BoneSampler.Channel]
    }

    /// 一套骨骼的姿势（按 glTF 里的节点编号）
    struct Pose {
        var translation: [SIMD3<Float>]
        var rotation: [simd_quatf]
        var scale: [SIMD3<Float>]
    }

    /// instantiate() 做出来的一套
    struct Instance {
        let root: SCNNode
        /// 按 glTF 里的节点编号
        let nodes: [SCNNode]
        /// 这一套自己的材质（挨打闪白只闪这一个人）
        let materials: [SCNMaterial]
        /// 描边（半透明时藏起来，不然透出一圈黑）
        let outlines: [SCNNode]
    }

    /// Exact inputs supplied to this holder's SCNSkinner constructor. On the
    /// observed iOS 26.5 runtime, boneWeights/boneIndices getters returned empty
    /// sources immediately after a valid construction. An empty getter cannot
    /// authorize invented rigid weights or a substitute skeleton.
    struct SkinSources {
        let weights: SCNGeometrySource
        let indices: SCNGeometrySource
    }
    private final class SkinSourceBinding: NSObject {
        weak var holder: SCNNode?
        weak var geometry: SCNGeometry?
        weak var skinner: SCNSkinner?
        let boneIDs: [ObjectIdentifier]
        let sources: SkinSources
        init(holder: SCNNode, geometry: SCNGeometry, skinner: SCNSkinner,
             bones: [SCNNode], sources: SkinSources) {
            self.holder = holder; self.geometry = geometry; self.skinner = skinner
            boneIDs = bones.map(ObjectIdentifier.init); self.sources = sources
            super.init()
        }
    }
    /// The private class metatype has a stable identity for this process.
    /// Its full identifier bits are only an opaque association key; the
    /// resulting pointer is never dereferenced or used as a mutable registry.
    private static var skinSourcesKey: UnsafeRawPointer {
        UnsafeRawPointer(bitPattern: UInt(bitPattern: ObjectIdentifier(SkinSourceBinding.self)))!
    }

    /// One creation path for imported geometry, corrected personal binds and
    /// explicit synthetic fixtures. Snapshot bytes before invoking SceneKit;
    /// the retained sources themselves are not passed to that native call.
    /// No global registry or node-retaining metadata cycle is introduced.
    @discardableResult
    static func installSkinner(on holder: SCNNode, geometry: SCNGeometry,
                               bones: [SCNNode], inverseBinds: [NSValue]?,
                               weights: SCNGeometrySource, indices: SCNGeometrySource,
                               skeleton: SCNNode?,
                               baseGeometryBindTransform: SCNMatrix4 = SCNMatrix4Identity) -> SCNSkinner {
        func snapshot(_ source: SCNGeometrySource) -> SCNGeometrySource {
            let bytes = source.data.withUnsafeBytes { Data($0) }
            return SCNGeometrySource(data: bytes, semantic: source.semantic, vectorCount: source.vectorCount,
                usesFloatComponents: source.usesFloatComponents, componentsPerVector: source.componentsPerVector,
                bytesPerComponent: source.bytesPerComponent, dataOffset: source.dataOffset, dataStride: source.dataStride)
        }
        let sources = SkinSources(weights: snapshot(weights), indices: snapshot(indices))
        // A caller may itself be rebuilding from another holder's retained
        // inputs. Isolate the native upload as well, so neither that record nor
        // the imported template can be changed or released by framework work.
        let upload = SkinSources(weights: snapshot(weights), indices: snapshot(indices))
        let skinner = SCNSkinner(baseGeometry: geometry, bones: bones,
            boneInverseBindTransforms: inverseBinds, boneWeights: upload.weights, boneIndices: upload.indices)
        skinner.skeleton = skeleton; skinner.baseGeometryBindTransform = baseGeometryBindTransform
        holder.geometry = geometry; holder.skinner = skinner
        // SCNNode is an Objective-C object; its public API has no userData
        // property. An association belongs to this exact holder and is not a
        // shared mutable dictionary that a cloned holder could overwrite.
        // https://developer.apple.com/documentation/objectivec/objc_setassociatedobject(_:_:_:_:)
        let binding = SkinSourceBinding(holder: holder, geometry: geometry,
            skinner: skinner, bones: bones, sources: sources)
        objc_setAssociatedObject(holder, skinSourcesKey, binding, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return skinner
    }

    /// The construction record survives a detached skinner. Its weights may
    /// have been supplied separately and never appear on the base geometry.
    static func hasSkinBinding(on holder: SCNNode) -> Bool {
        objc_getAssociatedObject(holder, skinSourcesKey) != nil
    }

    /// A cloned holder, replaced geometry/skinner or reordered bones cannot
    /// reuse another construction's sources. Missing/stale input is a failure;
    /// there is deliberately no fallback to empty framework getters.
    static func skinSources(for holder: SCNNode) -> SkinSources? {
        guard let binding = objc_getAssociatedObject(holder, skinSourcesKey) as? SkinSourceBinding,
              binding.holder === holder, let geometry = holder.geometry,
              binding.geometry === geometry, let skinner = holder.skinner,
              binding.skinner === skinner, skinner.baseGeometry === geometry,
              skinner.bones.map(ObjectIdentifier.init) == binding.boneIDs else { return nil }
        return binding.sources
    }

    /// An authenticated source export may name a descendant as its skeleton
    /// root even though its joint table also includes an ancestor. Callers must
    /// opt in after verifying that export; ordinary glTF loading stays strict.
    struct SkinRootCorrection {
        let declared: Int
        let corrected: Int
    }

    private struct NodeInfo {
        var name: String
        var children: [Int]
        var matrix: SCNMatrix4?
        var mesh: Int?
        var skin: Int?
    }

    private struct Primitive {
        let geometry: SCNGeometry
        let boneIndices: SCNGeometrySource?
        let boneWeights: SCNGeometrySource?
        /// Compact active-joint subset & remapped indices when a primitive uses far fewer bones than an oversized (>64-bone) skin.
        let compactJoints: [Int]?
        let compactBoneIndices: SCNGeometrySource?
        /// 描边用的：顶点一样，法线换成同一位置上的平均
        let hull: SCNGeometry?
    }

    private struct Skin {
        let joints: [Int]
        let inverseBinds: [NSValue]
        let skeleton: Int
    }

    let names: [String]
    /// 没有动画时每个节点的样子
    let restPose: Pose
    /// 动画里动到的节点（骨骼）
    let animated: [Int]
    let clips: [String: Clip]
    private let nodes: [NodeInfo]
    private let parents: [Int?]
    private let roots: [Int]
    private let meshes: [[Primitive]]
    private let skins: [Skin]

    /// Static scenery can share an instanced scene-node template. Skinned meshes
    /// need their own bone hierarchy and must never reuse a cloned skinner.
    var hasSkinning: Bool { !skins.isEmpty }
    /// Names from the decoded model; binding manifests may not name materials
    /// that only exist in a different character export.
    var materialNames: Set<String> {
        Set(meshes.flatMap { $0 }.flatMap { $0.geometry.materials }.compactMap(\.name))
    }

    /// Evaluates the exact model-space 3D position of a local point attached to `nodeIndex` in `pose`
    /// without instantiating SceneKit nodes (used to measure true blade-tip & foot-tip strike peaks).
    func worldPosition(ofLocalPoint localPoint: SIMD3<Float>, onNode nodeIndex: Int, in pose: Pose) -> SIMD3<Float> {
        guard nodeIndex >= 0 && nodeIndex < parents.count else { return localPoint }
        var p = SIMD4<Float>(localPoint.x, localPoint.y, localPoint.z, 1.0)
        var cur: Int? = nodeIndex
        var hops = 0
        while let idx = cur, hops < 64 {
            let mat = nodes[idx].matrix.map { simd_float4x4($0) } ?? pose.transform(idx)
            p = mat * p
            cur = parents[idx]
            hops += 1
        }
        return SIMD3<Float>(p.x, p.y, p.z)
    }

    /// Pure parsing shared by the original loader and the lobby's texture preparation.
    static func unpack(_ file: Data) throws -> ([String: Any], Data?) {
        let json: [String: Any]
        var binary: Data?
        if file.count >= 12, file.prefix(4) == Data("glTF".utf8) {
            // .glb：12 字节文件头，然后一块块：JSON、二进制
            var offset = 12
            var jsonData: Data?
            while offset + 8 <= file.count {
                let length = Int(file.uint32(at: offset)), type = file.uint32(at: offset + 4)
                let end = min(offset + 8 + length, file.count)
                let body = file.subdata(in: (file.startIndex + offset + 8)..<(file.startIndex + end))
                if type == 0x4E4F534A { jsonData = body } else if type == 0x004E4942 { binary = body }
                offset = end
            }
            guard let jsonData, let object = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else { throw LoadError.badFormat }
            json = object
        } else {
            guard let object = try? JSONSerialization.jsonObject(with: file) as? [String: Any] else { throw LoadError.badFormat }
            json = object
        }
        return (json, binary)
    }

    /// animations：只读这几段动画（一个角色文件里有七十多段，用不上的不读）；nil 全读。
    /// maxTexture：贴图最大边长。smoothNormals：角色把同一位置的法线并成一条，光是圆的，箱子石头不要
    init(url: URL, sourceData: Data? = nil, validatedContainer: Container? = nil,
         animations wanted: Set<String>? = nil, maxTexture: CGFloat = 512, smoothNormals: Bool = false,
         physicallyBased: Bool = false, sourceLocationMaterials: Set<String> = [],
         linearVertexColorMaterials: Set<String> = [],
         preparedOpaquePixels: [Int: ArenaOpaquePNG.Image] = [:],
         skinRootCorrections: [Int: SkinRootCorrection] = [:]) throws {
        // SceneKit 建网格、贴图必须在主线程。放在后台建，过一会儿渲染线程会 EXC_BREAKPOINT
        guard Thread.isMainThread else { throw LoadError.offMain }
        guard let file = validatedContainer?.data ?? sourceData ?? (try? Data(contentsOf: url)) else { throw LoadError.unreadable }
        let json: [String: Any]
        let binary: Data?
        if let validatedContainer {
            json = validatedContainer.json
            binary = validatedContainer.binary
        } else {
            (json, binary) = try Self.unpack(file)
        }
        let folder = url.deletingLastPathComponent()

        // 缓冲区
        let bufferList = json["buffers"] as? [[String: Any]] ?? []
        let buffers: [Data] = bufferList.enumerated().map { index, buffer in
            if let uri = buffer["uri"] as? String {
                return (try? Data(contentsOf: folder.appendingPathComponent(uri))) ?? Data()
            }
            return index == 0 ? (binary ?? Data()) : Data()
        }
        let reader = AccessorReader(buffers: buffers, views: json["bufferViews"] as? [[String: Any]] ?? [],
                                    accessors: json["accessors"] as? [[String: Any]] ?? [])

        // A source image can be shared by opaque and transparent materials.
        // Keep separate variants, before UIKit/SceneKit can premultiply RGB.
        let imageDefinitions = json["images"] as? [[String: Any]] ?? []
        var imageVariants: [String: UIImage] = [:]
        func loadImage(_ index: Int, _ ignoringAlpha: Bool) throws -> UIImage {
            guard imageDefinitions.indices.contains(index) else { throw LoadError.badFormat }
            let key = "\(index):\(ignoringAlpha)"
            if let image = imageVariants[key] { return image }
            let definition = imageDefinitions[index]
            let decoded: UIImage?
            if let predecoded = validatedContainer?.predecodedImages[key] {
                decoded = UIImage(cgImage: predecoded)
            } else if ignoringAlpha, let pixels = preparedOpaquePixels[index] {
                decoded = TextureCache.opaqueImage(pixels).map { TextureCache.shrink($0, to: maxTexture) }
            } else if let uri = definition["uri"] as? String {
                decoded = TextureCache.shared.image(at: folder.appendingPathComponent(uri),
                    maxSize: maxTexture, ignoringAlpha: ignoringAlpha)
            } else if let view = definition["bufferView"] as? Int, let data = reader.viewData(view) {
                decoded = TextureCache.image(data: data, maxSize: maxTexture, ignoringAlpha: ignoringAlpha)
            } else {
                decoded = nil
            }
            guard let decoded else { throw LoadError.badFormat }
            imageVariants[key] = decoded
            return decoded
        }
        let textures = json["textures"] as? [[String: Any]] ?? []
        let materialDefinitions = json["materials"] as? [[String: Any]] ?? []
        let samplers = json["samplers"] as? [[String: Any]] ?? []
        let materials: [SCNMaterial] = try materialDefinitions.map { info in
            let material = try Self.material(info, textures: textures, samplers: samplers,
                                             physicallyBased: physicallyBased, image: loadImage)
            if let name = info["name"] as? String, sourceLocationMaterials.contains(name) {
                guard material.lightingModel == .constant,
                      (info["extras"] as? [String: Any])?["sf3Lightmap"] != nil else { throw LoadError.badFormat }
                // The captured location shader doubles vertex RGB before the
                // base texture and baked lightmap multiply. Keep coverage separate.
                let gain = "\(Self.sourceLocationColorMarker)\n#pragma body\n_surface.diffuse.rgb *= 2.0;"
                var modifiers = material.shaderModifiers ?? [:]
                modifiers[.surface] = Self.combiningShaderModifiers(modifiers[.surface] ?? "", gain)
                material.shaderModifiers = modifiers
            }
            return material
        }

        // 网格
        meshes = try (json["meshes"] as? [[String: Any]] ?? []).map { mesh in
            try (mesh["primitives"] as? [[String: Any]] ?? []).compactMap { primitive throws -> Primitive? in
                guard (primitive["mode"] as? Int ?? 4) == 4,
                      let attributes = primitive["attributes"] as? [String: Int],
                      let positionIndex = attributes["POSITION"] else { return nil }
                let positions = reader.floats(positionIndex)
                let count = positions.count / 3
                guard count > 0 else { return nil }
                let vertices = GLTFModel.source(positions, .vertex, width: 3)
                var sources = [vertices]
                var normals: [Float] = []
                var shadingNormals: [Float] = []
                if let normalIndex = attributes["NORMAL"] {
                    normals = reader.floats(normalIndex)
                    if normals.count == count * 3 {
                        shadingNormals = smoothNormals ? GLTFModel.smoothed(normals, at: positions) : normals
                        sources.append(GLTFModel.source(shadingNormals, .normal, width: 3))
                    }
                }
                var hasExplicitTangent = false
                if let tangentIndex = attributes["TANGENT"] {
                    let tangents = reader.floats(tangentIndex)
                    if tangents.count == count * 4 {
                        sources.append(GLTFModel.source(tangents, .tangent, width: 4))
                        hasExplicitTangent = true
                    }
                }
                var uv0: [Float] = []
                if let uvIndex = attributes["TEXCOORD_0"] {
                    uv0 = reader.floats(uvIndex)
                    if uv0.count == count * 2 { sources.append(GLTFModel.source(uv0, .texcoord, width: 2)) }
                }
                // Baked scenery uses a separate atlas UV set. Preserve its
                // channel number instead of sampling it with the diffuse UVs.
                let materialIndex = primitive["material"] as? Int
                let materialName = materialIndex.flatMap { index -> String? in
                    guard materialDefinitions.indices.contains(index) else { return nil }
                    return materialDefinitions[index]["name"] as? String
                }
                if let materialName, sourceLocationMaterials.contains(materialName) {
                    var colors = [Float](repeating: 1, count: count * 4)
                    if let colorIndex = attributes["COLOR_0"] {
                        let definitions = json["accessors"] as? [[String: Any]] ?? []
                        guard definitions.indices.contains(colorIndex),
                              definitions[colorIndex]["componentType"] as? Int == 5126,
                              definitions[colorIndex]["type"] as? String == "VEC4" else { throw LoadError.badFormat }
                        let source = reader.floats(colorIndex)
                        // This verified scene export stored Unity UNorm8 colors
                        // as FLOAT byte values. This opt-in must not reinterpret
                        // normalized glTF colors in any other model.
                        guard source.count == colors.count,
                              source.allSatisfy({ $0.isFinite && (0...255).contains($0) }) else { throw LoadError.badFormat }
                        for vertex in 0..<count {
                            for channel in 0..<3 { colors[vertex * 4 + channel] = source[vertex * 4 + channel] / 255 }
                        }
                    }
                    // Source vertex alpha controls optional mesh animation, not
                    // material coverage. The static scene keeps color alpha at one.
                    sources.append(GLTFModel.source(colors, .color, width: 4))
                } else if let materialName, linearVertexColorMaterials.contains(materialName),
                          let colorIndex = attributes["COLOR_0"] {
                    // glTF FLOAT VEC3 stores linear albedo. SceneKit modulates diffuse
                    // with .color, so only expand RGB to opaque RGBA, with no gain.
                    let definitions = json["accessors"] as? [[String: Any]] ?? []
                    guard definitions.indices.contains(colorIndex),
                          definitions[colorIndex]["componentType"] as? Int == 5126,
                          definitions[colorIndex]["type"] as? String == "VEC3" else { throw LoadError.badFormat }
                    let rgb = reader.floats(colorIndex)
                    guard rgb.count == count * 3,
                          rgb.allSatisfy({ $0.isFinite && (0...1).contains($0) }) else { throw LoadError.badFormat }
                    var colors = [Float](repeating: 1, count: count * 4)
                    for vertex in 0..<count {
                        for channel in 0..<3 { colors[vertex * 4 + channel] = rgb[vertex * 3 + channel] }
                    }
                    sources.append(GLTFModel.source(colors, .color, width: 4))
                }
                let lightmap = materialIndex.flatMap { index -> Any? in
                    guard materialDefinitions.indices.contains(index) else { return nil }
                    return (materialDefinitions[index]["extras"] as? [String: Any])?["sf3Lightmap"]
                }
                let needsLightmapUV = lightmap != nil && materialIndex.map {
                    materials.indices.contains($0) && materials[$0].multiply.mappingChannel == 1
                } == true
                if let uvIndex = attributes["TEXCOORD_1"] {
                    let uvs = reader.floats(uvIndex)
                    if let baseUV = attributes["TEXCOORD_0"], reader.floats(baseUV).count == count * 2,
                       uvs.count == count * 2 {
                        sources.append(GLTFModel.source(uvs, .texcoord, width: 2))
                    } else if needsLightmapUV { throw LoadError.badFormat }
                } else if needsLightmapUV { throw LoadError.badFormat }
                var indices: [UInt32] = (primitive["indices"] as? Int).map { reader.integers($0) }
                    ?? (0..<UInt32(count)).map { $0 }
                guard !indices.isEmpty, indices.allSatisfy({ Int($0) < count }) else { return nil }
                indices = Self.outwardTriangleIndices(indices, positions: positions, normals: normals)
                if physicallyBased && !hasExplicitTangent && shadingNormals.count == count * 3 && uv0.count == count * 2 {
                    let computed = Self.computedTangents(positions: positions, normals: shadingNormals, uvs: uv0, indices: indices)
                    sources.append(GLTFModel.source(computed, .tangent, width: 4))
                }
                let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
                let geometry = SCNGeometry(sources: sources, elements: [element])
                let opaque = materialIndex.flatMap { materialDefinitions.indices.contains($0) ? materialDefinitions[$0]["alphaMode"] as? String : nil } ?? "OPAQUE"
                // A solid hull would fill masked holes or surround translucent
                // surfaces with opaque ink. Only opaque primitives get a hull.
                let hull = !physicallyBased && normals.count == count * 3 && opaque == "OPAQUE"
                    ? SCNGeometry(sources: [vertices, GLTFModel.source(GLTFModel.smoothed(normals, at: positions), .normal, width: 3)], elements: [element])
                    : nil
                if let material = primitive["material"] as? Int, materials.indices.contains(material) {
                    geometry.materials = [materials[material]]
                }
                var boneIndices: SCNGeometrySource?
                var boneWeights: SCNGeometrySource?
                var compactJoints: [Int]?
                var compactBoneIndices: SCNGeometrySource?
                if let jointIndex = attributes["JOINTS_0"], let weightIndex = attributes["WEIGHTS_0"] {
                    let joints = reader.integers(jointIndex).map { UInt16(clamping: $0) }
                    let weights = reader.floats(weightIndex)
                    if joints.count == count * 4, weights.count == count * 4 {
                        boneIndices = SCNGeometrySource(data: joints.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: .boneIndices,
                                                        vectorCount: count, usesFloatComponents: false, componentsPerVector: 4,
                                                        bytesPerComponent: 2, dataOffset: 0, dataStride: 8)
                        boneWeights = GLTFModel.source(weights, .boneWeights, width: 4)
                        var usedSet = Set<Int>()
                        usedSet.reserveCapacity(64)
                        for idx in 0..<joints.count where weights[idx] > 0.0005 {
                            usedSet.insert(Int(joints[idx]))
                        }
                        let sortedUsed = usedSet.sorted()
                        if !sortedUsed.isEmpty {
                            var remap: [Int: UInt16] = [:]
                            remap.reserveCapacity(sortedUsed.count)
                            for (localIdx, origJoint) in sortedUsed.enumerated() {
                                remap[origJoint] = UInt16(localIdx)
                            }
                            var remapped = [UInt16](repeating: 0, count: joints.count)
                            for idx in 0..<joints.count where weights[idx] > 0.0005 {
                                remapped[idx] = remap[Int(joints[idx])] ?? 0
                            }
                            compactJoints = sortedUsed
                            compactBoneIndices = SCNGeometrySource(
                                data: remapped.withUnsafeBufferPointer { Data(buffer: $0) },
                                semantic: .boneIndices,
                                vectorCount: count,
                                usesFloatComponents: false,
                                componentsPerVector: 4,
                                bytesPerComponent: 2,
                                dataOffset: 0,
                                dataStride: 8
                            )
                        }
                    }
                }
                return Primitive(geometry: geometry, boneIndices: boneIndices, boneWeights: boneWeights,
                                 compactJoints: compactJoints, compactBoneIndices: compactBoneIndices, hull: hull)
            }
        }

        // 节点
        var restTranslation: [SIMD3<Float>] = []
        var restRotation: [simd_quatf] = []
        var restScale: [SIMD3<Float>] = []
        var infos: [NodeInfo] = []
        for (index, node) in (json["nodes"] as? [[String: Any]] ?? []).enumerated() {
            var info = NodeInfo(name: node["name"] as? String ?? "node\(index)", children: node["children"] as? [Int] ?? [])
            if let m = node["matrix"] as? [Double], m.count == 16 { info.matrix = SCNMatrix4(columnMajor: m.map(Float.init)) }
            let t = node["translation"] as? [Double] ?? []
            let r = node["rotation"] as? [Double] ?? []
            let s = node["scale"] as? [Double] ?? []
            restTranslation.append(t.count == 3 ? SIMD3(Float(t[0]), Float(t[1]), Float(t[2])) : .zero)
            restRotation.append(r.count == 4 ? Self.unit(simd_quatf(ix: Float(r[0]), iy: Float(r[1]), iz: Float(r[2]), r: Float(r[3])))
                                             : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1))
            restScale.append(s.count == 3 ? SIMD3(Float(s[0]), Float(s[1]), Float(s[2])) : SIMD3(repeating: 1))
            info.mesh = node["mesh"] as? Int
            info.skin = node["skin"] as? Int
            infos.append(info)
        }
        nodes = infos
        names = infos.map(\.name)
        restPose = Pose(translation: restTranslation, rotation: restRotation, scale: restScale)
        var parentList = [Int?](repeating: nil, count: infos.count)
        for (index, info) in infos.enumerated() {
            for child in info.children where parentList.indices.contains(child) && parentList[child] == nil && child != index {
                parentList[child] = index
            }
        }
        let sceneIndex = json["scene"] as? Int ?? 0
        let scenes = json["scenes"] as? [[String: Any]] ?? []
        roots = scenes.indices.contains(sceneIndex)
            ? (scenes[sceneIndex]["nodes"] as? [Int] ?? []).filter { infos.indices.contains($0) }
            : infos.indices.filter { parentList[$0] == nil }
        // Some source packs keep an unused exporter parent in the node table,
        // while the selected scene explicitly starts at its mesh child. Honor
        // the scene roots; attaching them under that unused parent hides the
        // entire imported model when instantiate() assembles the scene.
        for index in roots { parentList[index] = nil }
        parents = parentList

        // 骨骼
        let skinDefinitions = json["skins"] as? [[String: Any]] ?? []
        guard skinRootCorrections.keys.allSatisfy({ skinDefinitions.indices.contains($0) }) else {
            throw LoadError.badFormat
        }
        skins = try skinDefinitions.enumerated().map { skinIndex, skin in
            let joints = skin["joints"] as? [Int] ?? []
            guard !joints.isEmpty, joints.allSatisfy({ infos.indices.contains($0) }),
                  let common = Self.commonAncestor(of: joints, parents: parentList) else { throw LoadError.badFormat }
            let skeleton: Int
            if let correction = skinRootCorrections[skinIndex] {
                guard skin["skeleton"] as? Int == correction.declared,
                      joints.contains(correction.declared), correction.corrected == common,
                      correction.declared != correction.corrected else { throw LoadError.badFormat }
                skeleton = correction.corrected
            } else {
                skeleton = skin["skeleton"] as? Int ?? common
            }
            guard infos.indices.contains(skeleton),
                  Self.commonAncestor(of: joints + [skeleton], parents: parentList) == skeleton else { throw LoadError.badFormat }
            var inverse: [NSValue] = []
            if let accessor = skin["inverseBindMatrices"] as? Int {
                let values = reader.floats(accessor)
                inverse = stride(from: 0, to: values.count - 15, by: 16).map {
                    NSValue(scnMatrix4: SCNMatrix4(columnMajor: Array(values[$0..<($0 + 16)])))
                }
            }
            while inverse.count < joints.count { inverse.append(NSValue(scnMatrix4: SCNMatrix4Identity)) }
            return Skin(joints: joints, inverseBinds: Array(inverse.prefix(joints.count)), skeleton: skeleton)
        }

        // 动画
        var clipList: [String: Clip] = [:]
        var moved = Set<Int>()
        for animation in json["animations"] as? [[String: Any]] ?? [] {
            let name = animation["name"] as? String ?? "animation\(clipList.count)"
            if let wanted, !wanted.contains(name) { continue }
            let samplers = animation["samplers"] as? [[String: Any]] ?? []
            var timesByAccessor: [Int: [Float]] = [:]
            var channels: [BoneSampler.Channel] = []
            for channel in animation["channels"] as? [[String: Any]] ?? [] {
                guard let samplerIndex = channel["sampler"] as? Int, samplers.indices.contains(samplerIndex),
                      let target = channel["target"] as? [String: Any], let node = target["node"] as? Int, infos.indices.contains(node),
                      let input = samplers[samplerIndex]["input"] as? Int, let output = samplers[samplerIndex]["output"] as? Int else { continue }
                let path: BoneSampler.Channel.Path
                switch target["path"] as? String {
                case "translation": path = .translation
                case "rotation": path = .rotation
                case "scale": path = .scale
                default: continue
                }
                let width = path == .rotation ? 4 : 3
                let interpolation = samplers[samplerIndex]["interpolation"] as? String ?? "LINEAR"
                var times: [Float]
                if let sharedTimes = timesByAccessor[input] {
                    times = sharedTimes
                } else {
                    times = reader.floats(input)
                    timesByAccessor[input] = times
                }
                var values = reader.floats(output)
                // 三次样条的每个关键帧存了三份（入切线、值、出切线），只取中间的值，当成线性
                if interpolation == "CUBICSPLINE" {
                    values = stride(from: 0, to: values.count - 3 * width + 1, by: 3 * width).flatMap {
                        Array(values[($0 + width)..<($0 + 2 * width)])
                    }
                }
                let keys = min(times.count, values.count / width)
                guard keys > 0 else { continue }
                if times.count != keys { times = Array(times.prefix(keys)) }
                if values.count != keys * width { values = Array(values.prefix(keys * width)) }
                channels.append(BoneSampler.Channel(node: node, path: path, times: times, values: values, step: interpolation == "STEP"))
                moved.insert(node)
            }
            let duration = channels.compactMap { $0.times.last }.max() ?? 0
            clipList[name] = Clip(name: name, duration: duration, channels: channels)
        }
        clips = clipList
        animated = moved.sorted()
    }

    // Keep this operation separate from SceneKit's `multiply` property, which
    // the game uses for team tint, freezing and flashes. glTF factors are linear
    // multipliers before lighting; alpha coverage is evaluated after sampling.
    // https://registry.khronos.org/glTF/specs/2.0/glTF-2.0.html#alpha-coverage
    static let materialSurfaceMarker = "// glTF base color and coverage"
    static let sourceLocationColorMarker = "// Source location vertex RGB gain"

    private enum AlphaMode: String { case opaque = "OPAQUE", mask = "MASK", blend = "BLEND" }

    private static func material(_ info: [String: Any], textures: [[String: Any]],
                                 samplers: [[String: Any]], physicallyBased: Bool,
                                 image: (Int, Bool) throws -> UIImage) throws -> SCNMaterial {
        let pbr = info["pbrMetallicRoughness"] as? [String: Any] ?? [:]
        let factor: [Double]
        if let value = pbr["baseColorFactor"] {
            guard let components = value as? [Double], components.count == 4,
                  components.allSatisfy({ $0.isFinite && (0...1).contains($0) }) else { throw LoadError.badFormat }
            factor = components
        } else { factor = [1, 1, 1, 1] }
        guard let alpha = AlphaMode(rawValue: info["alphaMode"] as? String ?? "OPAQUE") else { throw LoadError.badFormat }
        let cutoff = info["alphaCutoff"] as? Double ?? 0.5
        if alpha == .mask {
            guard cutoff.isFinite, cutoff >= 0 else { throw LoadError.badFormat }
        }
        // MASK with cutoff zero accepts every pixel, including zero alpha.
        // Like OPAQUE it must preserve the original RGB before premultiplication.
        let ignoresTextureAlpha = alpha == .opaque || (alpha == .mask && cutoff == 0)
        let material = SCNMaterial()
        material.name = info["name"] as? String ?? ""
        material.lightingModel = .lambert
        material.isDoubleSided = info["doubleSided"] as? Bool ?? false
        material.transparencyMode = .aOne
        material.transparency = 1
        material.transparent.contents = UIColor.white
        // Keeping SceneKit's alpha blend equation also preserves an app-driven
        // node opacity fade. OPAQUE/MASK force the *base color* alpha to one.
        material.blendMode = .alpha
        material.readsFromDepthBuffer = true
        material.writesToDepthBuffer = alpha != .blend
        var multiplier = factor
        if let value = pbr["baseColorTexture"] {
            guard let reference = value as? [String: Any], (reference["texCoord"] as? Int ?? 0) == 0,
                  (reference["extensions"] as? [String: Any] ?? [:]).isEmpty,
                  let index = reference["index"] as? Int, textures.indices.contains(index),
                  let source = textures[index]["source"] as? Int else { throw LoadError.badFormat }
            material.diffuse.contents = try image(source, ignoresTextureAlpha)
            let sampler: [String: Any]
            if let index = textures[index]["sampler"] as? Int {
                guard samplers.indices.contains(index) else { throw LoadError.badFormat }
                sampler = samplers[index]
            } else { sampler = [:] }
            try configureSampler(sampler, property: material.diffuse)
        } else {
            // A factor without a texture is already linear, not an sRGB color
            // byte. Keep a UIColor so existing stage palette selection works.
            guard let space = CGColorSpace(name: CGColorSpace.linearSRGB),
                  let color = CGColor(colorSpace: space, components: [CGFloat(factor[0]), CGFloat(factor[1]), CGFloat(factor[2]), 1]) else { throw LoadError.badFormat }
            material.diffuse.contents = UIColor(cgColor: color)
            multiplier = [1, 1, 1, factor[3]]
        }
        let components = multiplier.map { String(Float($0)) }.joined(separator: ", ")
        var body = "float gltfSampleAlpha = _surface.diffuse.a;\n"
        body += "float4 gltfBaseColor = _surface.diffuse * float4(\(components));\n"
        switch alpha {
        case .opaque:
            body += "gltfBaseColor.a = 1.0;\n"
        case .mask:
            // All thresholds > 1 reject every fragment; cap only the literal to
            // keep very large valid JSON values representable by the GPU float.
            // A positive Double cutoff may underflow when encoded as a Float;
            // zero coverage must still be rejected before unpremultiplication.
            let emptyCoverage = cutoff > 0 ? "gltfBaseColor.a <= 0.0 || " : ""
            body += "if (\(emptyCoverage)gltfBaseColor.a < \(String(Float(min(cutoff, 2))))) { discard_fragment(); }\n"
            // SceneKit samples premultiplied RGB. A surviving masked pixel is
            // opaque, so remove its original sample alpha, not factor alpha.
            // At cutoff zero the source was made opaque before sampling;
            // otherwise a zero-alpha sample has already been discarded.
            body += "gltfBaseColor.rgb /= gltfSampleAlpha;\n"
            body += "gltfBaseColor.a = 1.0;\n"
        case .blend:
            // Keep premultiplied RGB consistent with the factor-adjusted alpha.
            // Texture alpha and node opacity must not be multiplied twice.
            body += "gltfBaseColor.rgb *= \(String(Float(multiplier[3])));\n"
        }
        body += "_surface.diffuse = gltfBaseColor;"
        material.shaderModifiers = [.surface: "\(materialSurfaceMarker)\n#pragma body\n{\n\(body)\n}"]
        if alpha == .blend {
            // SceneKit cannot infer transparency introduced by a surface
            // modifier. Keep this pragma out of the surface color-grade chain.
            material.shaderModifiers?[.fragment] = "#pragma transparent\n#pragma body\n_output.color.a *= 1.0; // Preserve coverage while keeping a valid fragment body."
        }
        if let glow = info["emissiveFactor"] as? [Double], glow.count == 3, glow.contains(where: { $0 > 0 }) {
            material.emission.contents = UIColor(red: glow[0], green: glow[1], blue: glow[2], alpha: 1)
        }
        if physicallyBased {
            // Opt-in for the authored fighter. Existing arena material behavior
            // stays unchanged. glTF packs roughness in G and metalness in B.
            material.lightingModel = .physicallyBased
            let roughness = pbr["roughnessFactor"] as? Double ?? 1
            let metalness = pbr["metallicFactor"] as? Double ?? 1
            guard roughness.isFinite, metalness.isFinite,
                  (0...1).contains(roughness), (0...1).contains(metalness) else { throw LoadError.badFormat }
            material.roughness.contents = roughness; material.metalness.contents = metalness
            func linearImage(_ source: UIImage) -> UIImage {
                guard let cg = source.cgImage,
                      let linearSpace = CGColorSpace(name: CGColorSpace.linearSRGB),
                      let retagged = cg.copy(colorSpace: linearSpace) else { return source }
                return UIImage(cgImage: retagged, scale: source.scale, orientation: source.imageOrientation)
            }
            func setTexture(_ value: Any, on property: SCNMaterialProperty, linear: Bool = false) throws {
                guard let reference = value as? [String: Any], (reference["texCoord"] as? Int ?? 0) == 0,
                      (reference["extensions"] as? [String: Any] ?? [:]).isEmpty,
                      let index = reference["index"] as? Int, textures.indices.contains(index),
                      let source = textures[index]["source"] as? Int else { throw LoadError.badFormat }
                let loaded = try image(source, true)
                property.contents = linear ? linearImage(loaded) : loaded
                let samplerIndex = textures[index]["sampler"] as? Int
                if let samplerIndex, !samplers.indices.contains(samplerIndex) { throw LoadError.badFormat }
                try configureSampler(samplerIndex.map { samplers[$0] } ?? [:], property: property)
            }
            if let packed = pbr["metallicRoughnessTexture"] {
                try setTexture(packed, on: material.roughness, linear: true)
                try setTexture(packed, on: material.metalness, linear: true)
                material.roughness.textureComponents = .green; material.roughness.intensity = CGFloat(roughness)
                material.metalness.textureComponents = .blue; material.metalness.intensity = CGFloat(metalness)
            }
            if let normal = info["normalTexture"] as? [String: Any] {
                try setTexture(normal, on: material.normal, linear: true)
                let strength = normal["scale"] as? Double ?? 1
                guard strength.isFinite else { throw LoadError.badFormat }
                material.normal.intensity = CGFloat(strength)
            }
            if let occlusion = info["occlusionTexture"] as? [String: Any] {
                try setTexture(occlusion, on: material.ambientOcclusion, linear: true)
                let strength = occlusion["strength"] as? Double ?? 1
                guard strength.isFinite else { throw LoadError.badFormat }
                material.ambientOcclusion.textureComponents = .red
                material.ambientOcclusion.intensity = CGFloat(strength)
            }
            if let emissiveTex = info["emissiveTexture"] as? [String: Any] {
                try setTexture(emissiveTex, on: material.emission, linear: false)
            }
        }
        let extensions = info["extensions"] as? [String: Any] ?? [:]
        if extensions["KHR_materials_unlit"] != nil { material.lightingModel = .constant }
        if let value = (info["extras"] as? [String: Any])?["sf3Lightmap"] {
            guard extensions["KHR_materials_unlit"] != nil,
                  let reference = value as? [String: Any], reference["texCoord"] as? Int == 1,
                  let index = reference["index"] as? Int, textures.indices.contains(index),
                  let source = textures[index]["source"] as? Int else { throw LoadError.badFormat }
            let lightmap = try image(source, true)
            material.multiply.contents = lightmap
            // Background layers can reference a small uniform placeholder
            // lightmap without a second UV set. Every coordinate samples the
            // same value; spatial lightmaps still require their own UVs.
            material.multiply.mappingChannel = isUniformLightmap(lightmap) ? 0 : 1
            let samplerIndex = textures[index]["sampler"] as? Int
            if let samplerIndex, !samplers.indices.contains(samplerIndex) { throw LoadError.badFormat }
            try configureSampler(samplerIndex.map { samplers[$0] } ?? [:], property: material.multiply)
        }
        return material
    }

    private static func isUniformLightmap(_ image: UIImage) -> Bool {
        guard let cg = image.cgImage, cg.width > 0, cg.height > 0,
              cg.width <= 64, cg.height <= 64 else { return false }
        // Inspect the full small texture, never infer uniformity from one
        // sampled pixel or scan a large atlas on the main thread.
        var pixels = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        let decoded = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: bytes.baseAddress, width: cg.width, height: cg.height,
                    bitsPerComponent: 8, bytesPerRow: cg.width * 4, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .none
            context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            return true
        }
        return decoded && pixels.indices.allSatisfy { pixels[$0] == pixels[$0 % 4] }
    }

    private static func configureSampler(_ sampler: [String: Any], property: SCNMaterialProperty) throws {
        func wrap(_ value: Int) throws -> SCNWrapMode {
            switch value {
            case 10497: return .repeat
            case 33071: return .clamp
            case 33648: return .mirror
            default: throw LoadError.badFormat
            }
        }
        property.wrapS = try wrap(sampler["wrapS"] as? Int ?? 10497)
        property.wrapT = try wrap(sampler["wrapT"] as? Int ?? 10497)
        switch sampler["magFilter"] as? Int ?? 9729 {
        case 9728: property.magnificationFilter = .nearest
        case 9729: property.magnificationFilter = .linear
        default: throw LoadError.badFormat
        }
        // glTF leaves omitted filters implementation-dependent. Preserve the
        // loader's existing trilinear choice, but honor every explicit mode.
        switch sampler["minFilter"] as? Int ?? 9987 {
        case 9728: property.minificationFilter = .nearest; property.mipFilter = .none
        case 9729: property.minificationFilter = .linear; property.mipFilter = .none
        case 9984: property.minificationFilter = .nearest; property.mipFilter = .nearest
        case 9985: property.minificationFilter = .linear; property.mipFilter = .nearest
        case 9986: property.minificationFilter = .nearest; property.mipFilter = .linear
        case 9987: property.minificationFilter = .linear; property.mipFilter = .linear
        default: throw LoadError.badFormat
        }
    }

    /// Preserve pragma/uniform declarations outside the shader body, and give
    /// each effect its own local scope when tint, toon and concealment combine.
    static func combiningShaderModifiers(_ first: String, _ second: String) -> String {
        func parts(_ code: String) -> (header: String, body: String) {
            guard let marker = code.range(of: "#pragma body") else { return ("", code) }
            return (String(code[..<marker.lowerBound]), String(code[marker.upperBound...]))
        }
        let a = parts(first), b = parts(second)
        // Custom argument declarations precede pipeline pragmas. In particular
        // a BLEND marker must survive adding concealment's uniform declaration.
        var pipeline: [String] = []
        let declarations = (a.header + "\n" + b.header).components(separatedBy: "\n").filter { line in
            let directive = line.trimmingCharacters(in: .whitespaces)
            if directive == "#pragma transparent" || directive == "#pragma opaque" {
                if !pipeline.contains(directive) { pipeline.append(directive) }
                return false
            }
            return true
        }.joined(separator: "\n")
        return "\(declarations)\n\(pipeline.joined(separator: "\n"))\n#pragma body\n{\n\(a.body)\n}\n{\n\(b.body)\n}"
    }

    private static func commonAncestor(of indices: [Int], parents: [Int?]) -> Int? {
        func ancestors(_ index: Int) -> [Int] {
            var result: [Int] = [], seen = Set<Int>(), next: Int? = index
            while let current = next {
                guard parents.indices.contains(current), seen.insert(current).inserted else { return [] }
                result.append(current)
                next = parents[current]
            }
            return result
        }
        guard let first = indices.first else { return nil }
        let others = indices.dropFirst().map { Set(ancestors($0)) }
        return ancestors(first).first { candidate in others.allSatisfy { $0.contains(candidate) } }
    }

    /// 按名字找节点
    func node(named name: String) -> Int? {
        names.firstIndex(of: name)
    }

    /// Pure source FK for fixed-step attachments. It never reads SceneKit's
    /// last displayed pose, so several simulation steps in one refresh retain
    /// every weapon trajectory sample.
    func sourceTransform(of index: Int, pose: Pose) -> simd_float4x4? {
        guard nodes.indices.contains(index), pose.translation.count == nodes.count,
              pose.rotation.count == nodes.count, pose.scale.count == nodes.count else { return nil }
        var result = matrix_identity_float4x4, current: Int? = index
        var visited = Set<Int>()
        while let value = current {
            guard nodes.indices.contains(value), visited.insert(value).inserted else { return nil }
            let local = !animated.contains(value) ? nodes[value].matrix.map(simd_float4x4.init) : nil
            result = (local ?? pose.transform(value)) * result
            current = parents[value]
        }
        return result
    }

    /// 这个节点和它下面所有的节点
    func subtree(of index: Int) -> Set<Int> {
        guard nodes.indices.contains(index) else { return [] }
        var result: Set<Int> = [index]
        var stack = [index]
        while let current = stack.popLast() {
            for child in nodes[current].children where parents.indices.contains(child) && parents[child] == current && !result.contains(child) {
                result.insert(child)
                stack.append(child)
            }
        }
        return result
    }

    /// 做一套新的节点（骨骼、蒙皮、自己的材质）。shareMaterials：大家共用一份材质（树、箱子这种不会闪的摆设）；
    /// outline：给每块网格套一层描边，用这个材质（ArenaArt.outline：沿法线撑开、只画背面）
    func instantiate(shareMaterials: Bool = false, outline: SCNMaterial? = nil, pruneUnusedSkinJoints: Bool = false) -> Instance {
        let made = nodes.indices.map { index -> SCNNode in
            let node = SCNNode()
            node.name = nodes[index].name
            if let matrix = nodes[index].matrix {
                node.transform = matrix
            } else {
                node.simdPosition = restPose.translation[index]
                node.simdOrientation = restPose.rotation[index]
                node.simdScale = restPose.scale[index]
            }
            return node
        }
        for (index, info) in nodes.enumerated() {
            for child in info.children where made.indices.contains(child) && parents[child] == index {
                made[index].addChildNode(made[child])
            }
        }
        var copies: [ObjectIdentifier: SCNMaterial] = [:]
        var owned: [SCNMaterial] = []
        var shells: [SCNNode] = []
        for (index, info) in nodes.enumerated() {
            guard let mesh = info.mesh, meshes.indices.contains(mesh) else { continue }
            let skin = info.skin.flatMap { skins.indices.contains($0) ? skins[$0] : nil }
            for primitive in meshes[mesh] {
                let geometry: SCNGeometry
                if shareMaterials {
                    geometry = primitive.geometry
                } else {
                    // 顶点数据共用，材质各一份
                    geometry = primitive.geometry.copy() as? SCNGeometry ?? primitive.geometry
                    geometry.materials = primitive.geometry.materials.map { material in
                        if let copy = copies[ObjectIdentifier(material)] { return copy }
                        let copy = material.copy() as? SCNMaterial ?? material
                        copies[ObjectIdentifier(material)] = copy
                        owned.append(copy)
                        return copy
                    }
                }
                let holder = SCNNode(geometry: geometry)
                var parts = [(holder, geometry)]
                if let outline, let hull = primitive.hull {
                    let shellGeometry = hull.copy() as? SCNGeometry ?? hull
                    shellGeometry.materials = [outline]
                    let shell = SCNNode(geometry: shellGeometry)
                    shell.castsShadow = false
                    parts.append((shell, shellGeometry))
                    shells.append(shell)
                }
                for (part, partGeometry) in parts {
                    if let skin, !skin.joints.isEmpty, skin.joints.allSatisfy({ made.indices.contains($0) }),
                       let indices = primitive.boneIndices, let weights = primitive.boneWeights {
                        // SceneKit expects the root of the bone hierarchy, not
                        // the mesh node (which may be a sibling of every bone).
                        if pruneUnusedSkinJoints,
                           let subset = primitive.compactJoints,
                           let compactIndices = primitive.compactBoneIndices,
                           subset.count < skin.joints.count,
                           subset.allSatisfy({ skin.joints.indices.contains($0) }) {
                            let compactBones = subset.map { made[skin.joints[$0]] }
                            let compactInverseBinds = subset.map { skin.inverseBinds[$0] }
                            Self.installSkinner(on: part, geometry: partGeometry,
                                bones: compactBones, inverseBinds: compactInverseBinds,
                                weights: weights, indices: compactIndices, skeleton: made[skin.skeleton])
                        } else {
                            Self.installSkinner(on: part, geometry: partGeometry,
                                bones: skin.joints.map { made[$0] }, inverseBinds: skin.inverseBinds,
                                weights: weights, indices: indices, skeleton: made[skin.skeleton])
                        }
                    }
                    made[index].addChildNode(part)
                }
            }
        }
        let root = SCNNode()
        for index in roots where made[index].parent == nil { root.addChildNode(made[index]) }
        return Instance(root: root, nodes: made, materials: owned, outlines: shells)
    }

    /// Some bundled character meshes have inward triangle winding but outward normals.
    /// Double-sided body materials conceal it; a front-culled outline then covers the body.
    /// Repair only inconsistent triangles, once during loading, before making either mesh.
    static func outwardTriangleIndices(_ indices: [UInt32], positions: [Float], normals: [Float]) -> [UInt32] {
        guard positions.count == normals.count, positions.count.isMultiple(of: 3),
              indices.count.isMultiple(of: 3),
              indices.allSatisfy({ Int($0) < positions.count / 3 }) else { return indices }
        func vector(_ values: [Float], _ index: UInt32) -> SIMD3<Float> {
            let offset = Int(index) * 3
            return SIMD3(values[offset], values[offset + 1], values[offset + 2])
        }
        var result = indices
        for offset in stride(from: 0, to: indices.count, by: 3) {
            let a = indices[offset], b = indices[offset + 1], c = indices[offset + 2]
            let face = simd_cross(vector(positions, b) - vector(positions, a),
                                  vector(positions, c) - vector(positions, a))
            let normal = vector(normals, a) + vector(normals, b) + vector(normals, c)
            if simd_dot(face, normal) < 0 { result.swapAt(offset + 1, offset + 2) }
        }
        return result
    }

    /// Computes orthonormal Lengyel `VEC4` tangent frames `(tx, ty, tz, handedness)` for PBR
    /// meshes that do not carry explicit glTF `TANGENT` attributes (such as our 4 hero GLBs),
    /// eliminating SceneKit screen-space derivative (`dFdx`/`dFdy`) normal-map faceting on curved armor & faces.
    static func computedTangents(
        positions: [Float],
        normals: [Float],
        uvs: [Float],
        indices: [UInt32]
    ) -> [Float] {
        let count = positions.count / 3
        guard count > 0, normals.count == count * 3, uvs.count == count * 2 else {
            return [Float](repeating: 0, count: count * 4)
        }
        var tan1 = [SIMD3<Float>](repeating: .zero, count: count)
        var tan2 = [SIMD3<Float>](repeating: .zero, count: count)
        let triCount = indices.count / 3
        for tri in 0..<triCount {
            let i0 = Int(indices[tri * 3])
            let i1 = Int(indices[tri * 3 + 1])
            let i2 = Int(indices[tri * 3 + 2])
            guard i0 < count, i1 < count, i2 < count else { continue }
            let p0 = SIMD3<Float>(positions[i0 * 3], positions[i0 * 3 + 1], positions[i0 * 3 + 2])
            let p1 = SIMD3<Float>(positions[i1 * 3], positions[i1 * 3 + 1], positions[i1 * 3 + 2])
            let p2 = SIMD3<Float>(positions[i2 * 3], positions[i2 * 3 + 1], positions[i2 * 3 + 2])
            let e1 = p1 - p0
            let e2 = p2 - p0
            let du1 = uvs[i1 * 2] - uvs[i0 * 2]
            let dv1 = uvs[i1 * 2 + 1] - uvs[i0 * 2 + 1]
            let du2 = uvs[i2 * 2] - uvs[i0 * 2]
            let dv2 = uvs[i2 * 2 + 1] - uvs[i0 * 2 + 1]
            let det = du1 * dv2 - du2 * dv1
            guard det.isFinite, abs(det) > 1e-8 else { continue }
            let invDet = 1.0 / det
            let t = (e1 * dv2 - e2 * dv1) * invDet
            let b = (e2 * du1 - e1 * du2) * invDet
            guard t.x.isFinite && t.y.isFinite && t.z.isFinite && b.x.isFinite && b.y.isFinite && b.z.isFinite else {
                continue
            }
            tan1[i0] += t; tan1[i1] += t; tan1[i2] += t
            tan2[i0] += b; tan2[i1] += b; tan2[i2] += b
        }
        var out = [Float](repeating: 0, count: count * 4)
        for v in 0..<count {
            let rawN = SIMD3<Float>(normals[v * 3], normals[v * 3 + 1], normals[v * 3 + 2])
            let n = simd_length_squared(rawN) > 1e-10 ? simd_normalize(rawN) : SIMD3<Float>(0, 1, 0)
            let tAcc = tan1[v]
            let tOrtho = tAcc - n * simd_dot(n, tAcc)
            let t: SIMD3<Float>
            if simd_length_squared(tOrtho) > 1e-10 {
                t = simd_normalize(tOrtho)
            } else {
                let ref = abs(n.y) < 0.9 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
                t = simd_normalize(simd_cross(ref, n))
            }
            let w: Float = simd_dot(simd_cross(n, t), tan2[v]) < 0 ? -1.0 : 1.0
            let base = v * 4
            out[base] = t.x
            out[base + 1] = t.y
            out[base + 2] = t.z
            out[base + 3] = w
        }
        return out
    }

    /// 同一个位置上的几个顶点（硬边处拆开的，法线不同）法线取平均：描边沿这个方向撑开，硬边上不裂开
    private static func smoothed(_ normals: [Float], at positions: [Float]) -> [Float] {
        let count = min(positions.count, normals.count) / 3
        var groups: [SIMD3<Int32>: Int] = [:]
        var sums: [SIMD3<Float>] = []
        var group = [Int](repeating: 0, count: count)
        for v in 0..<count {
            let key = SIMD3(quantized(positions[v * 3]), quantized(positions[v * 3 + 1]), quantized(positions[v * 3 + 2]))
            let g: Int
            if let found = groups[key] {
                g = found
            } else {
                g = sums.count
                groups[key] = g
                sums.append(.zero)
            }
            group[v] = g
            sums[g] += SIMD3(normals[v * 3], normals[v * 3 + 1], normals[v * 3 + 2])
        }
        var result = normals
        for v in 0..<count {
            let sum = sums[group[v]]
            let length = simd_length(sum)
            // 正反两面叠在一起的（披风）加起来是零，用原来的
            guard length > 1e-4 else { continue }
            let unit = sum / length
            result[v * 3] = unit.x
            result[v * 3 + 1] = unit.y
            result[v * 3 + 2] = unit.z
        }
        return result
    }

    /// 位置按 0.1 毫米取整（同一点的几个顶点算一组）
    private static func quantized(_ value: Float) -> Int32 {
        let scaled = (value * 10_000).rounded()
        return scaled.isFinite ? Int32(max(min(scaled, 2e9), -2e9)) : 0
    }

    private static func source(_ values: [Float], _ semantic: SCNGeometrySource.Semantic, width: Int) -> SCNGeometrySource {
        SCNGeometrySource(data: values.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: semantic,
                          vectorCount: values.count / width, usesFloatComponents: true, componentsPerVector: width,
                          bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0, dataStride: MemoryLayout<Float>.size * width)
    }

    static func unit(_ q: simd_quatf) -> simd_quatf { simd_quatf(BoneSampler.unit(q.bone)) }

    /// 自己插值。simd_slerp 在 iOS 27 上会进 atan2，然后按坏地址读内存（SIGBUS）
    static func mix(_ a: simd_quatf, _ b: simd_quatf, _ t: Float) -> simd_quatf {
        simd_quatf(BoneSampler.mix(a.bone, b.bone, t))
    }

    /// 相对静止姿势把旋转推远。给挥击、跑步加一层，不新做动画
    static func exaggerated(_ rest: simd_quatf, _ pose: simd_quatf, _ gain: Float) -> simd_quatf {
        simd_quatf(BoneSampler.exaggerate(rest.bone, pose.bone, gain))
    }
}

extension GLTFModel.Clip {
    /// 第 time 秒（超出就停在头尾）每根骨骼的样子写进 pose；这段动画没动到的骨骼不改
    func sample(at time: Float, into pose: inout GLTFModel.Pose) {
        BoneSampler.sample(time, channels) { node, value in
            switch value {
            case .translation(let v):
                if pose.translation.indices.contains(node) { pose.translation[node] = SIMD3(v.x, v.y, v.z) }
            case .rotation(let q):
                if pose.rotation.indices.contains(node) { pose.rotation[node] = simd_quatf(q) }
            case .scale(let v):
                if pose.scale.indices.contains(node) { pose.scale[node] = SIMD3(v.x, v.y, v.z) }
            }
        }
    }
}

private extension simd_quatf {
    var bone: BoneSampler.Quat { BoneSampler.Quat(x: vector.x, y: vector.y, z: vector.z, w: vector.w) }
    init(_ q: BoneSampler.Quat) { self.init(ix: q.x, iy: q.y, iz: q.z, r: q.w) }
}

extension GLTFModel.Pose {
    /// Keep uniquely owned buffers between frames instead of copying the rest pose
    /// and triggering three copy-on-write allocations for every animation layer.
    mutating func reset(from rest: Self) {
        if translation.count != rest.translation.count { translation = rest.translation }
        else { for i in translation.indices { translation[i] = rest.translation[i] } }
        if rotation.count != rest.rotation.count { rotation = rest.rotation }
        else { for i in rotation.indices { rotation[i] = rest.rotation[i] } }
        if scale.count != rest.scale.count { scale = rest.scale }
        else { for i in scale.indices { scale[i] = rest.scale[i] } }
    }

    /// 往 other 靠：weight 0 不变，1 完全变成 other；只动 nodes 里的这些骨骼
    mutating func blend<Nodes: Sequence>(toward other: GLTFModel.Pose, weight: Float, nodes: Nodes) where Nodes.Element == Int {
        guard weight > 0 else { return }
        let w = min(weight, 1)
        for i in nodes {
            guard translation.indices.contains(i), other.translation.indices.contains(i),
                  scale.indices.contains(i), other.scale.indices.contains(i),
                  rotation.indices.contains(i), other.rotation.indices.contains(i) else { continue }
            translation[i] += (other.translation[i] - translation[i]) * w
            scale[i] += (other.scale[i] - scale[i]) * w
            rotation[i] = w >= 1 ? GLTFModel.unit(other.rotation[i]) : GLTFModel.mix(rotation[i], other.rotation[i], w)
        }
    }

    /// 一根骨骼相对它上一级的变换（先缩放、再旋转、再平移）
    func transform(_ i: Int) -> simd_float4x4 {
        var m = simd_float4x4(rotation[i])
        m.columns.0 *= scale[i].x
        m.columns.1 *= scale[i].y
        m.columns.2 *= scale[i].z
        m.columns.3 = SIMD4(translation[i], 1)
        return m
    }
}

/// 几个模型共用的贴图文件只读一次（树、石头、旗子共用一张）
private final class TextureCache: @unchecked Sendable {
    static let shared = TextureCache()
    private let lock = NSLock()
    private var images: [String: UIImage] = [:]

    func image(at url: URL, maxSize: CGFloat, ignoringAlpha: Bool) -> UIImage? {
        lock.lock()
        defer { lock.unlock() }
        let key = "\(url.path)@\(Int(maxSize)):\(ignoringAlpha)"
        if let image = images[key] { return image }
        let decoded: UIImage?
        if ignoringAlpha {
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
            decoded = Self.opaqueImage(data: data)
        } else {
            decoded = UIImage(contentsOfFile: url.path)
        }
        guard let decoded else { return nil }
        let shrunk = Self.shrink(decoded, to: maxSize)
        images[key] = shrunk
        return shrunk
    }

    static func image(data: Data, maxSize: CGFloat, ignoringAlpha: Bool) -> UIImage? {
        guard let decoded = ignoringAlpha ? opaqueImage(data: data) : UIImage(data: data) else { return nil }
        return shrink(decoded, to: maxSize)
    }

    private static func opaqueImage(data: Data) -> UIImage? {
        if ArenaOpaquePNG.isPNG(data) {
            // Decode PNG samples before Image I/O or UIKit can premultiply them:
            // alpha-zero RGB cannot be recovered from a premultiplied image.
            // glTF baseColor uses sRGB and ignores image color-profile metadata.
            // https://registry.khronos.org/glTF/specs/2.0/glTF-2.0.html#images
            return ArenaOpaquePNG.decode(data).flatMap { opaqueImage($0) }
        }

        // JPEG and other Image I/O formats are safe only when they have no alpha.
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        let byteLimit = 64 * 1024 * 1024
        guard data.count <= byteLimit,
              let source = CGImageSourceCreateWithData(data as CFData, options),
              CGImageSourceGetCount(source) == 1,
              let image = CGImageSourceCreateImageAtIndex(source, 0, options),
              image.width > 0, image.height > 0,
              image.width <= 8192, image.height <= 8192,
              image.width * image.height <= byteLimit / 4,
              image.bitsPerComponent == 8, !image.bitmapInfo.contains(.floatComponents),
              let space = image.colorSpace, space.model == .rgb else { return nil }
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return UIImage(cgImage: image)
        default:
            // Alpha-bearing formats need a decoder that preserves source RGB.
            return nil
        }
    }

    static func opaqueImage(_ pixels: ArenaOpaquePNG.Image) -> UIImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: pixels.rgba as CFData) else { return nil }
        let bitmap = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
            .union(.byteOrder32Big)
        guard let image = CGImage(width: pixels.width, height: pixels.height,
            bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: pixels.width * 4,
            space: space, bitmapInfo: bitmap, provider: provider, decode: nil,
            shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: image)
    }

    static func shrink(_ image: UIImage, to maxSize: CGFloat) -> UIImage {
        let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        guard max(size.width, size.height) > maxSize else { return image }
        let factor = maxSize / max(size.width, size.height)
        let target = CGSize(width: (size.width * factor).rounded(), height: (size.height * factor).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}

/// 按 glTF 的 accessor 读出数（浮点、整数；交错存放、归一化的整数都照规矩转好）
private struct AccessorReader {
    let buffers: [Data]
    let views: [[String: Any]]
    let accessors: [[String: Any]]

    private struct Layout {
        let data: Data
        /// 第一个元素从 data 的第几个字节开始
        let start: Int
        let stride: Int
        let count: Int
        let width: Int
        let type: Int
        let size: Int
        let normalized: Bool
    }

    private static let components = ["SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT2": 4, "MAT3": 9, "MAT4": 16]
    private static let sizes = [5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4]

    func viewData(_ index: Int) -> Data? {
        guard views.indices.contains(index) else { return nil }
        let view = views[index]
        guard let buffer = view["buffer"] as? Int, buffers.indices.contains(buffer) else { return nil }
        let offset = view["byteOffset"] as? Int ?? 0
        let length = view["byteLength"] as? Int ?? 0
        let data = buffers[buffer]
        guard offset >= 0, length >= 0, offset + length <= data.count else { return nil }
        return data.subdata(in: (data.startIndex + offset)..<(data.startIndex + offset + length))
    }

    private func layout(_ index: Int) -> Layout? {
        guard accessors.indices.contains(index) else { return nil }
        let accessor = accessors[index]
        guard let viewIndex = accessor["bufferView"] as? Int, views.indices.contains(viewIndex),
              let type = accessor["componentType"] as? Int, let size = Self.sizes[type],
              let width = Self.components[accessor["type"] as? String ?? ""] else { return nil }
        let view = views[viewIndex]
        guard let buffer = view["buffer"] as? Int, buffers.indices.contains(buffer) else { return nil }
        let data = buffers[buffer]
        let viewStart = view["byteOffset"] as? Int ?? 0
        let viewLength = view["byteLength"] as? Int ?? 0
        let count = accessor["count"] as? Int ?? 0
        let stride = (view["byteStride"] as? Int).flatMap { $0 > 0 ? $0 : nil } ?? size * width
        let start = viewStart + (accessor["byteOffset"] as? Int ?? 0)
        // 最后一个元素也得在这一段里
        guard count > 0, viewStart >= 0, viewStart + viewLength <= data.count,
              start + (count - 1) * stride + size * width <= viewStart + viewLength else { return nil }
        return Layout(data: data, start: start, stride: stride, count: count, width: width, type: type, size: size,
                      normalized: accessor["normalized"] as? Bool ?? false)
    }

    func floats(_ index: Int) -> [Float] {
        guard let layout = layout(index) else { return [] }
        let total = layout.count * layout.width
        var result = [Float](repeating: 0, count: total)
        layout.data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            if layout.type == 5126 && layout.stride == 4 * layout.width {
                // 最常见：紧挨着的 32 位浮点，整段拷出来
                result.withUnsafeMutableBytes { target in
                    target.copyMemory(from: UnsafeRawBufferPointer(rebasing: raw[layout.start..<(layout.start + total * 4)]))
                }
                return
            }
            for element in 0..<layout.count {
                for component in 0..<layout.width {
                    let at = layout.start + element * layout.stride + component * layout.size
                    result[element * layout.width + component] = Self.float(raw, at: at, type: layout.type, normalized: layout.normalized)
                }
            }
        }
        return result
    }

    func integers(_ index: Int) -> [UInt32] {
        guard let layout = layout(index) else { return [] }
        var result = [UInt32](repeating: 0, count: layout.count * layout.width)
        layout.data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for element in 0..<layout.count {
                for component in 0..<layout.width {
                    let at = layout.start + element * layout.stride + component * layout.size
                    let value: UInt32
                    switch layout.size {
                    case 1: value = UInt32(raw[at])
                    case 2: value = UInt32(UInt16(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt16.self)))
                    default: value = UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self))
                    }
                    result[element * layout.width + component] = value
                }
            }
        }
        return result
    }

    private static func float(_ raw: UnsafeRawBufferPointer, at: Int, type: Int, normalized: Bool) -> Float {
        switch type {
        case 5126:
            return Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self)))
        case 5121:
            return Float(raw[at]) / (normalized ? 255 : 1)
        case 5123:
            return Float(UInt16(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt16.self))) / (normalized ? 65535 : 1)
        case 5120:
            let value = Float(Int8(bitPattern: raw[at]))
            return normalized ? max(value / 127, -1) : value
        case 5122:
            let value = Float(Int16(bitPattern: UInt16(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt16.self))))
            return normalized ? max(value / 32767, -1) : value
        default:
            return Float(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self)))
        }
    }
}

private extension Data {
    func uint32(at offset: Int) -> UInt32 {
        var value: UInt32 = 0
        for k in 0..<4 { value |= UInt32(self[startIndex + offset + k]) << (8 * k) }
        return value
    }
}

private extension SCNMatrix4 {
    /// glTF 的矩阵按列存
    init(columnMajor m: [Float]) {
        self.init(m11: m[0], m12: m[1], m13: m[2], m14: m[3],
                  m21: m[4], m22: m[5], m23: m[6], m24: m[7],
                  m31: m[8], m32: m[9], m33: m[10], m34: m[11],
                  m41: m[12], m42: m[13], m43: m[14], m44: m[15])
    }
}
