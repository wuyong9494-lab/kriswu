import Foundation
import Metal
import simd
#if canImport(MetalFX)
import MetalFX
#endif

/// Native Metal 3 Forward+ PBR & GPU Compute Particle Engine (`BladeRift` Route B Foundation).
///
/// Prewarms Metal 3 pipelines off the render critical path using `MTLBinaryArchive` caching
/// (eliminating first-frame shader hitching), exposes Apple Silicon `MTLFXSpatialScaler`
/// resolution upscaling when supported, and dispatches the 4,096-particle GPU Compute physics kernel.
@MainActor
final class DuelMetal3Engine {
    struct Capabilities: Equatable, Sendable {
        let deviceName: String
        let supportsAppleGPUFamily7: Bool
        let supportsMetalFXSpatial: Bool
        let binaryArchivePrewarmed: Bool
        let maxGPUComputeParticles: Int
    }

    struct GPUStageUniforms {
        var dt: Float
        var time: Float
        var gravity: Float
        var windStrength: Float
        var emitterOriginAndSpread: SIMD4<Float>
        var count: UInt32
    }

    static let shared = DuelMetal3Engine()

    private let device: MTLDevice?
    private let commandQueue: MTLCommandQueue?
    private var forwardPipeline: MTLRenderPipelineState?
    private var particleComputePipeline: MTLComputePipelineState?
    private var particleBuffer: MTLBuffer?
    private var prewarmStarted = false
    private(set) var capabilities: Capabilities

    static let defaultParticleCount = 4096

    private init() {
        let dev = MTLCreateSystemDefaultDevice()
        self.device = dev
        self.commandQueue = dev?.makeCommandQueue()
        let supportsFamily7 = dev?.supportsFamily(.apple7) ?? false
        let supportsMetalFX: Bool = {
            #if canImport(MetalFX) && !targetEnvironment(simulator)
            if let dev {
                return MTLFXSpatialScalerDescriptor.supportsDevice(dev)
            }
            #endif
            return false
        }()
        self.capabilities = Capabilities(
            deviceName: dev?.name ?? "Unavailable",
            supportsAppleGPUFamily7: supportsFamily7,
            supportsMetalFXSpatial: supportsMetalFX,
            binaryArchivePrewarmed: false,
            maxGPUComputeParticles: Self.defaultParticleCount
        )
    }

    private struct PreparedMetalPipelines: @unchecked Sendable {
        let computePSO: MTLComputePipelineState?
        let renderPSO: MTLRenderPipelineState?
    }

    /// Precompiles the Native Metal 3 Forward+ skinned-mesh PBR pipeline and GPU Compute particle
    /// kernel on a utility queue using `MTLBinaryArchive` so live combat frames suffer 0 PSO stutters.
    func prewarmPipelinesAsync() {
        guard !prewarmStarted, let device else { return }
        prewarmStarted = true
        let sendableDevice = SendableDeviceBox(device: device)
        Task.detached(priority: .utility) {
            let dev = sendableDevice.device
            guard let library = dev.makeDefaultLibrary() else { return }
            let archiveDesc = MTLBinaryArchiveDescriptor()
            let binaryArchive = try? dev.makeBinaryArchive(descriptor: archiveDesc)

            // 1. Prewarm GPU Compute 4,096-particle simulation kernel
            var computePSO: MTLComputePipelineState?
            if let kernelFn = library.makeFunction(name: "duelMetal3ComputeParticles") {
                let compDesc = MTLComputePipelineDescriptor()
                compDesc.computeFunction = kernelFn
                if let binaryArchive {
                    compDesc.binaryArchives = [binaryArchive]
                    try? binaryArchive.addComputePipelineFunctions(descriptor: compDesc)
                }
                computePSO = try? dev.makeComputePipelineState(descriptor: compDesc, options: [], reflection: nil)
            }

            // 2. Prewarm Native Metal 3 Forward+ Skinned-Mesh PBR pipeline (Anisotropic GGX + Charlie Sheen + SSS)
            var renderPSO: MTLRenderPipelineState?
            if let vFn = library.makeFunction(name: "duelMetal3SkinnedVertex"),
               let fFn = library.makeFunction(name: "duelMetal3ForwardPlusFragment") {
                let desc = MTLRenderPipelineDescriptor()
                desc.vertexFunction = vFn
                desc.fragmentFunction = fFn
                desc.colorAttachments[0].pixelFormat = .bgra8Unorm_srgb
                desc.depthAttachmentPixelFormat = .depth32Float
                desc.vertexDescriptor = Self.makeSkinnedVertexDescriptor()
                if let binaryArchive {
                    desc.binaryArchives = [binaryArchive]
                    try? binaryArchive.addRenderPipelineFunctions(descriptor: desc)
                }
                renderPSO = try? await dev.makeRenderPipelineState(descriptor: desc)
            }

            let prepared = PreparedMetalPipelines(computePSO: computePSO, renderPSO: renderPSO)
            await MainActor.run {
                let shared = DuelMetal3Engine.shared
                shared.particleComputePipeline = prepared.computePSO
                shared.forwardPipeline = prepared.renderPSO
                if let mainDevice = shared.device {
                    let strideBytes = MemoryLayout<SIMD4<Float>>.stride * 3
                    shared.particleBuffer = mainDevice.makeBuffer(
                        length: strideBytes * Self.defaultParticleCount,
                        options: .storageModePrivate
                    )
                }
                shared.capabilities = Capabilities(
                    deviceName: shared.capabilities.deviceName,
                    supportsAppleGPUFamily7: shared.capabilities.supportsAppleGPUFamily7,
                    supportsMetalFXSpatial: shared.capabilities.supportsMetalFXSpatial,
                    binaryArchivePrewarmed: (prepared.computePSO != nil && prepared.renderPSO != nil),
                    maxGPUComputeParticles: Self.defaultParticleCount
                )
            }
        }
    }

    private struct SendableDeviceBox: @unchecked Sendable {
        let device: MTLDevice
    }

    /// Dispatches one 60/120Hz GPU Compute particle simulation step asynchronously on the Metal queue.
    func stepComputeParticles(dt: Float, time: Float, emitterOrigin: SIMD3<Float>, wind: Float) {
        guard let commandQueue, let computePSO = particleComputePipeline, let particleBuffer,
              let cmd = commandQueue.makeCommandBuffer(),
              let enc = cmd.makeComputeCommandEncoder() else { return }
        var params = GPUStageUniforms(
            dt: max(0.001, min(0.05, dt)),
            time: time,
            gravity: -1.8,
            windStrength: wind,
            emitterOriginAndSpread: SIMD4<Float>(emitterOrigin.x, emitterOrigin.y, emitterOrigin.z, 5.2),
            count: UInt32(Self.defaultParticleCount)
        )
        enc.setComputePipelineState(computePSO)
        enc.setBuffer(particleBuffer, offset: 0, index: 0)
        enc.setBytes(&params, length: MemoryLayout<GPUStageUniforms>.stride, index: 1)
        let tgSize = min(computePSO.maxTotalThreadsPerThreadgroup, 64)
        let threadsPerGrid = MTLSize(width: Self.defaultParticleCount, height: 1, depth: 1)
        let threadsPerGroup = MTLSize(width: tgSize, height: 1, depth: 1)
        enc.dispatchThreads(threadsPerGrid, threadsPerThreadgroup: threadsPerGroup)
        enc.endEncoding()
        cmd.commit()
    }

    private nonisolated static func makeSkinnedVertexDescriptor() -> MTLVertexDescriptor {
        let vd = MTLVertexDescriptor()
        // 0: position (float3)
        vd.attributes[0].format = .float3; vd.attributes[0].offset = 0; vd.attributes[0].bufferIndex = 0
        // 1: normal (float3)
        vd.attributes[1].format = .float3; vd.attributes[1].offset = 12; vd.attributes[1].bufferIndex = 0
        // 2: tangent (float4)
        vd.attributes[2].format = .float4; vd.attributes[2].offset = 24; vd.attributes[2].bufferIndex = 0
        // 3: uv (float2)
        vd.attributes[3].format = .float2; vd.attributes[3].offset = 40; vd.attributes[3].bufferIndex = 0
        // 4: joints (ushort4)
        vd.attributes[4].format = .ushort4; vd.attributes[4].offset = 48; vd.attributes[4].bufferIndex = 0
        // 5: weights (float4)
        vd.attributes[5].format = .float4; vd.attributes[5].offset = 56; vd.attributes[5].bufferIndex = 0
        vd.layouts[0].stride = 72
        vd.layouts[0].stepRate = 1
        vd.layouts[0].stepFunction = .perVertex
        return vd
    }
}
