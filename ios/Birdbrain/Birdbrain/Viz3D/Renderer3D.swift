import Metal
import MetalKit
import simd

/// Draws a `Scene3D.Frame` with Metal (DECISIONS.md #165): lines and soft round points, blended additively on black so
/// that crowded lines glow. Draws into the view's drawable, or into an offscreen texture (for tests and pictures).
final class Renderer3D {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let linePipeline: MTLRenderPipelineState
    private let pointPipeline: MTLRenderPipelineState
    static let pixelFormat = MTLPixelFormat.bgra8Unorm
    /// 4× multisampling: smooth edges on the thin lines.
    static let sampleCount = 4

    private struct Uniforms {
        var viewProjection: simd_float4x4
        var pointSize: Float
    }

    init?(device: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        // Compiled from source at start: building .metal files needs Xcode's separate Metal Toolchain (#165).
        guard let device, let queue = device.makeCommandQueue(), let library = try? device.makeLibrary(source: Self.shaderSource, options: nil),
              let vertexFn = library.makeFunction(name: "viz3dVertex"),
              let lineFn = library.makeFunction(name: "viz3dFragment"),
              let pointFn = library.makeFunction(name: "viz3dPointFragment") else { return nil }
        func pipeline(_ fragment: MTLFunction) -> MTLRenderPipelineState? {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = vertexFn
            d.fragmentFunction = fragment
            d.rasterSampleCount = Self.sampleCount
            let a = d.colorAttachments[0]!
            a.pixelFormat = Self.pixelFormat
            a.isBlendingEnabled = true
            a.rgbBlendOperation = .add
            a.alphaBlendOperation = .add
            a.sourceRGBBlendFactor = .sourceAlpha
            a.destinationRGBBlendFactor = .one // additive: overlaps add up to a glow
            a.sourceAlphaBlendFactor = .one
            a.destinationAlphaBlendFactor = .one
            return try? device.makeRenderPipelineState(descriptor: d)
        }
        guard let lines = pipeline(lineFn), let points = pipeline(pointFn) else { return nil }
        self.device = device
        self.queue = queue
        linePipeline = lines
        pointPipeline = points
    }

    /// Encodes the frame into `pass` (cleared to black) and commits; `drawable` is presented when given.
    func draw(_ frame: Scene3D.Frame, viewProjection: simd_float4x4, pass: MTLRenderPassDescriptor, drawable: MTLDrawable?,
              scale: Float, waitUntilDone: Bool = false) {
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let buffer = queue.makeCommandBuffer(), let enc = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        var u = Uniforms(viewProjection: viewProjection, pointSize: 5 * scale)
        func encode(_ vertices: [Scene3D.Vertex], _ pipeline: MTLRenderPipelineState, _ type: MTLPrimitiveType) {
            guard !vertices.isEmpty else { return }
            enc.setRenderPipelineState(pipeline)
            vertices.withUnsafeBytes { raw in
                if raw.count <= 4096 {
                    enc.setVertexBytes(raw.baseAddress!, length: raw.count, index: 0)
                } else if let b = device.makeBuffer(bytes: raw.baseAddress!, length: raw.count) {
                    enc.setVertexBuffer(b, offset: 0, index: 0)
                }
            }
            enc.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
            enc.drawPrimitives(type: type, vertexStart: 0, vertexCount: vertices.count)
        }
        encode(frame.lines, linePipeline, .line)
        encode(frame.points, pointPipeline, .point)
        enc.endEncoding()
        if let drawable { buffer.present(drawable) }
        buffer.commit()
        if waitUntilDone { buffer.waitUntilCompleted() }
    }

    /// The frame drawn offscreen, as an image (tests, previews).
    func image(_ frame: Scene3D.Frame, viewProjection: simd_float4x4, width: Int, height: Int) -> CGImage? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.pixelFormat, width: width, height: height, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .shared
        let m = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.pixelFormat, width: width, height: height, mipmapped: false)
        m.textureType = .type2DMultisample
        m.sampleCount = Self.sampleCount
        m.usage = .renderTarget
        m.storageMode = .private
        guard let texture = device.makeTexture(descriptor: d), let msaa = device.makeTexture(descriptor: m) else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = msaa
        pass.colorAttachments[0].resolveTexture = texture
        pass.colorAttachments[0].storeAction = .multisampleResolve
        draw(frame, viewProjection: viewProjection, pass: pass, drawable: nil, scale: Float(width) / 400, waitUntilDone: true)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// The shaders: coloured vertices through the camera matrix; soft round points.
    static let shaderSource = #"""
#include <metal_stdlib>
using namespace metal;

// The 3D view's one shader pair (DECISIONS.md #165): coloured vertices through the camera matrix; lines and points
// are blended additively by the pipeline, so where many cross they glow.

struct Vertex3D {
    float3 position;
    float4 color;
};

struct Uniforms3D {
    float4x4 viewProjection;
    float pointSize;
};

struct VertexOut {
    float4 position [[position]];
    float4 color;
    float pointSize [[point_size]];
};

vertex VertexOut viz3dVertex(const device Vertex3D *vertices [[buffer(0)]],
                             constant Uniforms3D &u [[buffer(1)]],
                             uint vid [[vertex_id]]) {
    VertexOut out;
    Vertex3D v = vertices[vid];
    out.position = u.viewProjection * float4(v.position, 1.0);
    out.color = v.color;
    // Nearer points look a little larger.
    out.pointSize = u.pointSize * clamp(4.0 / max(out.position.w, 0.5), 0.6, 2.0);
    return out;
}

fragment float4 viz3dFragment(VertexOut in [[stage_in]]) {
    return in.color;
}

fragment float4 viz3dPointFragment(VertexOut in [[stage_in]], float2 pc [[point_coord]]) {
    // Round, soft-edged points.
    float d = length(pc - 0.5) * 2.0;
    float a = smoothstep(1.0, 0.4, d);
    return float4(in.color.rgb, in.color.a * a);
}
"""#
}
