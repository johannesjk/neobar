import IOSurface
import Metal
import QuartzCore
import Shared

/// One drop as the shader knows it; the same order as in `LiquidShader`.
struct LiquidDrop {
    var box = SIMD4<Float>(), state = SIMD4<Float>(), level = SIMD4<Float>(), light = SIMD4<Float>(), lens = SIMD4<Float>(), more = SIMD4<Float>()
    var inks: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) = (.zero, .zero, .zero, .zero, .zero, .zero)
    static let mostInks = 6
}

/// Draws drops into pictures a layer can show. It exists only while a glass theme is chosen.
final class LiquidRenderer: @unchecked Sendable {
    private let queue: MTLCommandQueue, pipeline: MTLRenderPipelineState
    private var pictures: [(surface: IOSurfaceRef, texture: MTLTexture)] = []
    private var next = 0, size = (width: 0, height: 0)

    /// Compiling takes a moment, so nobody waits for it. Without a GPU there is none.
    static func make(_ done: @escaping @MainActor (LiquidRenderer?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let new = LiquidRenderer()
            DispatchQueue.main.async { MainActor.assumeIsolated { done(new) } }
        }
    }

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: LiquidShader.source, options: nil) else { return nil }
        let plan = MTLRenderPipelineDescriptor()
        plan.vertexFunction = library.makeFunction(name: "cover")
        plan.fragmentFunction = library.makeFunction(name: "pour")
        plan.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: plan) else { return nil }
        (self.queue, self.pipeline) = (queue, pipeline)
    }

    private func prepare(_ width: Int, _ height: Int) {
        guard size != (width, height) else { return }
        size = (width, height)
        let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        plan.usage = .renderTarget
        plan.storageMode = .shared
        pictures = (0..<3).compactMap { _ in
            let row = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, width * 4)
            guard let surface = IOSurfaceCreate([kIOSurfaceWidth: width, kIOSurfaceHeight: height, kIOSurfaceBytesPerElement: 4, kIOSurfaceBytesPerRow: row,
                                                 kIOSurfacePixelFormat: 0x42475241] as CFDictionary),
                  let texture = queue.device.makeTexture(descriptor: plan, iosurface: surface, plane: 0) else { return nil }
            if let name = CGColorSpace(name: CGColorSpace.sRGB)?.copyPropertyList() { IOSurfaceSetValue(surface, kIOSurfaceColorSpace, name) }
            return (surface, texture)
        }
    }

    /// `points` is the size of the bar. `done` gets the finished picture.
    @discardableResult func draw(_ drops: [LiquidDrop], points: CGSize, clear: Bool, _ done: @escaping @MainActor (IOSurfaceRef) -> Void) -> Bool {
        prepare(Int(points.width * 2), Int(points.height * 2))
        guard !drops.isEmpty, pictures.count == 3, let buffer = queue.makeCommandBuffer() else { return false }
        let picture = pictures[next], pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = picture.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let data = queue.device.makeBuffer(bytes: drops, length: MemoryLayout<LiquidDrop>.stride * drops.count),
              let pen = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        next = (next + 1) % 3
        var scene = SIMD4<Float>(Float(points.width), Float(points.height), clear ? 1 : 0, Float(drops.count))
        pen.setRenderPipelineState(pipeline)
        pen.setFragmentBytes(&scene, length: MemoryLayout<SIMD4<Float>>.size, index: 0)
        pen.setFragmentBuffer(data, offset: 0, index: 1)
        pen.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        pen.endEncoding()
        nonisolated(unsafe) let surface = picture.surface, report = done
        buffer.addCompletedHandler { _ in DispatchQueue.main.async { MainActor.assumeIsolated { report(surface) } } }
        buffer.commit()
        return true
    }
}
