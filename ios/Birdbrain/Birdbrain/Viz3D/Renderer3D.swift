import Metal
import MetalKit
import simd

/// Draws a `Scene3D.Frame` with Metal (DECISIONS.md #165, #169): every line is a soft glowing strip facing the camera
/// (a bright core in a wider halo, with light running along the strands), every point a soft round light, all blended
/// additively on black so that crowded strands glow. Draws into the view's drawable, or into an offscreen texture (for
/// tests and pictures).
final class Renderer3D {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let ribbonPipeline: MTLRenderPipelineState
    private let spritePipeline: MTLRenderPipelineState
    /// Vertex buffers reused frame after frame (three sets, so a frame still being drawn is never overwritten).
    private var buffers: [[MTLBuffer?]] = Array(repeating: [nil, nil], count: 3)
    private var frameIndex = 0
    static let pixelFormat = MTLPixelFormat.bgra8Unorm
    /// 4× multisampling: smooth edges.
    static let sampleCount = 4

    private struct Uniforms {
        var viewProjection: simd_float4x4
        /// The target's size in pixels.
        var viewport: SIMD2<Float>
        var time: Float
        /// Pixels per point.
        var scale: Float
    }

    init?(device: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        // Compiled from source at start: building .metal files needs Xcode's separate Metal Toolchain (#165).
        guard let device, let queue = device.makeCommandQueue(), let library = try? device.makeLibrary(source: Self.shaderSource, options: nil)
        else { return nil }
        func pipeline(_ vertex: String, _ fragment: String) -> MTLRenderPipelineState? {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = library.makeFunction(name: fragment)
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
        guard let ribbons = pipeline("ribbonVertex", "ribbonFragment"), let sprites = pipeline("spriteVertex", "spriteFragment")
        else { return nil }
        self.device = device
        self.queue = queue
        ribbonPipeline = ribbons
        spritePipeline = sprites
    }

    /// Encodes the frame into `pass` (cleared to black) and commits; `drawable` is presented when given.
    /// `size` is the target's size in pixels, `scale` its pixels per point.
    func draw(_ frame: Scene3D.Frame, viewProjection: simd_float4x4, time: Float, size: SIMD2<Float>, scale: Float,
              pass: MTLRenderPassDescriptor, drawable: MTLDrawable?, waitUntilDone: Bool = false) {
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let buffer = queue.makeCommandBuffer(), let enc = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        var u = Uniforms(viewProjection: viewProjection, viewport: size, time: time, scale: scale)
        frameIndex = (frameIndex + 1) % buffers.count
        func encode(_ vertices: [Scene3D.Vertex], _ pipeline: MTLRenderPipelineState, slot: Int) {
            guard !vertices.isEmpty else { return }
            let bytes = vertices.count * MemoryLayout<Scene3D.Vertex>.stride
            if (buffers[frameIndex][slot]?.length ?? 0) < bytes {
                buffers[frameIndex][slot] = device.makeBuffer(length: bytes * 3 / 2, options: .storageModeShared)
            }
            guard let vb = buffers[frameIndex][slot] else { return }
            vertices.withUnsafeBytes { vb.contents().copyMemory(from: $0.baseAddress!, byteCount: bytes) }
            enc.setRenderPipelineState(pipeline)
            enc.setVertexBuffer(vb, offset: 0, index: 0)
            enc.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
            enc.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
        }
        encode(frame.ribbons, ribbonPipeline, slot: 0)
        encode(frame.sprites, spritePipeline, slot: 1)
        enc.endEncoding()
        if let drawable { buffer.present(drawable) }
        buffer.commit()
        if waitUntilDone { buffer.waitUntilCompleted() }
    }

    /// The frame drawn offscreen, as an image (tests, previews). `scale`: pixels per point.
    func image(_ frame: Scene3D.Frame, viewProjection: simd_float4x4, time: Float, width: Int, height: Int, scale: Float) -> CGImage? {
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
        draw(frame, viewProjection: viewProjection, time: time, size: SIMD2(Float(width), Float(height)), scale: scale,
             pass: pass, drawable: nil, waitUntilDone: true)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// The shaders. A strip's corners are pushed out from its line, sideways on screen, by its half-width; a sprite's
    /// from its centre. Both fade softly from a bright core.
    static let shaderSource = #"""
#include <metal_stdlib>
using namespace metal;

struct Vertex3D {
    float3 a;
    float3 b;
    float4 color;
    float4 params;
};

struct Uniforms3D {
    float4x4 viewProjection;
    float2 viewport;
    float time;
    float scale;
};

struct VertexOut {
    float4 position [[position]];
    float4 color;
    float2 uv;
    float along;
};

vertex VertexOut ribbonVertex(const device Vertex3D *vertices [[buffer(0)]],
                              constant Uniforms3D &u [[buffer(1)]],
                              uint vid [[vertex_id]]) {
    Vertex3D v = vertices[vid];
    float4 ca = u.viewProjection * float4(v.a, 1.0);
    float4 cb = u.viewProjection * float4(v.b, 1.0);
    float2 dir = (cb.xy / cb.w - ca.xy / ca.w) * u.viewport;
    float len = length(dir);
    dir = len > 1e-5 ? dir / len : float2(1.0, 0.0);
    float2 normal = float2(-dir.y, dir.x);
    float4 c = v.params.y < 0.5 ? ca : cb;
    // The strip is drawn three times its core's width: the rest is halo.
    float halfWidth = v.params.z * u.scale * 3.0;
    c.xy += normal * v.params.x * halfWidth / u.viewport * 2.0 * c.w;
    VertexOut out;
    out.position = c;
    out.color = v.color;
    out.uv = float2(v.params.x, 0.0);
    out.along = v.params.w;
    return out;
}

fragment float4 ribbonFragment(VertexOut in [[stage_in]], constant Uniforms3D &u [[buffer(1)]]) {
    float d = abs(in.uv.x);
    float core = exp(-d * d * 28.0);
    float halo = exp(-d * d * 4.0) * (1.0 - d * d);
    float3 rgb = in.color.rgb;
    float a = in.color.a * (core + 0.16 * halo);
    if (in.along >= 0.0) {
        // Light running along the strand, from the sound to the bird.
        float phase = fract(in.along - u.time * 0.4);
        float pulse = exp(-pow((phase - 0.5) * 9.0, 2.0));
        rgb = mix(rgb, float3(1.0), 0.5 * pulse * core);
        a *= 1.0 + 3.0 * pulse;
    }
    return float4(rgb, a);
}

vertex VertexOut spriteVertex(const device Vertex3D *vertices [[buffer(0)]],
                              constant Uniforms3D &u [[buffer(1)]],
                              uint vid [[vertex_id]]) {
    Vertex3D v = vertices[vid];
    float4 c = u.viewProjection * float4(v.a, 1.0);
    // Nearer lights look a little larger; the quad is three times the light's radius, for its halo.
    float radius = v.params.z * u.scale * 3.0 * clamp(5.6 / max(c.w, 0.5), 0.6, 1.8);
    c.xy += v.params.xy * radius / u.viewport * 2.0 * c.w;
    VertexOut out;
    out.position = c;
    out.color = v.color;
    out.uv = v.params.xy;
    out.along = -1.0;
    return out;
}

fragment float4 spriteFragment(VertexOut in [[stage_in]]) {
    float d2 = dot(in.uv, in.uv);
    float core = exp(-d2 * 30.0);
    float halo = exp(-d2 * 4.0) * saturate(1.0 - d2);
    return float4(in.color.rgb, in.color.a * (core + 0.22 * halo));
}
"""#
}
