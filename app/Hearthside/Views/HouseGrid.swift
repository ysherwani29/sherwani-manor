import RealityKit
import UIKit

/// Both the ground grid and the weather fade over the same distance in points.
enum HouseEdgeFade {
    static func width(in size: CGSize) -> CGFloat {
        min(size.width, size.height) * 0.19
    }

    static func opacity(_ fraction: Float) -> Float {
        let t = min(1, max(0, fraction))
        return t * t * (3 - 2 * t)
    }
}

/// Project the grid into the house panel. The fade follows its edges as
/// the camera moves, independently of the house, weather and controls.
struct GridFade {
    static let reach: Float = 160
    private let eye, forward, right, up: SIMD3<Float>
    private let halfSize: SIMD2<Float>
    private let focalLength, feather: Float

    init(camera: CameraView, size: CGSize, fieldOfView: Float) {
        eye = camera.position
        forward = normalize(camera.target - camera.position)
        right = normalize(cross(forward, [0, 1, 0]))
        up = cross(right, forward)
        halfSize = [Float(size.width) / 2, Float(size.height) / 2]
        focalLength = halfSize.y / tan(fieldOfView * .pi / 360)
        feather = Float(HouseEdgeFade.width(in: size))
    }

    func opacity(at point: SIMD3<Float>) -> Float {
        let offset = point - eye
        let depth = dot(offset, forward)
        guard depth > 1, feather > 0 else { return 0 }
        let screen = SIMD2(dot(offset, right), dot(offset, up)) * (focalLength / depth)
        let inset = halfSize - abs(screen)
        let edge = min(inset.x, inset.y) / feather
        // Also soften the outer rows when zooming out reveals the end of the grid.
        let distance = (Self.reach - max(abs(point.x), abs(point.z))) / (Self.reach / 2)
        return HouseEdgeFade.opacity(min(edge, distance))
    }
}

/// Only the texture coordinates change during a gesture. A transparent-to-white
/// ramp keeps the lines a hairline wide and lets the house occlude them normally.
@MainActor
final class HouseGrid {
    let entity: ModelEntity
    private let mesh: LowLevelMesh
    private let points: [SIMD3<Float>]
    private var uniform = false

    init(lines: [SIMD3<Float>]) throws {
        var vertices: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        for i in stride(from: 0, to: lines.count, by: 2) {
            let start = lines[i], delta = lines[i + 1] - start
            let steps = max(1, Int(ceil(length(delta) / 4)))
            for j in 0...steps {
                let index = UInt32(vertices.count)
                vertices.append(start + delta * (Float(j) / Float(steps)))
                if j > 0 { indices.append(index - 1); indices.append(index) }
            }
        }
        points = vertices
        var descriptor = LowLevelMesh.Descriptor()
        descriptor.vertexAttributes = [
            .init(semantic: .position, format: .float3, offset: 0),
            .init(semantic: .uv0, format: .float2, layoutIndex: 1, offset: 0)
        ]
        descriptor.vertexLayouts = [
            .init(bufferIndex: 0, bufferStride: MemoryLayout<SIMD3<Float>>.stride),
            .init(bufferIndex: 1, bufferStride: MemoryLayout<SIMD2<Float>>.stride)
        ]
        descriptor.vertexCapacity = vertices.count
        descriptor.indexCapacity = indices.count
        descriptor.indexType = .uint32
        let mesh = try LowLevelMesh(descriptor: descriptor)
        self.mesh = mesh
        mesh.withUnsafeMutableBytes(bufferIndex: 0) { buffer in
            vertices.withUnsafeBytes { buffer.copyMemory(from: $0) }
        }
        mesh.withUnsafeMutableIndices { buffer in
            indices.withUnsafeBytes { buffer.copyMemory(from: $0) }
        }
        mesh.withUnsafeMutableBytes(bufferIndex: 1) { _ = $0.initializeMemory(as: UInt8.self, repeating: 0) }
        var bounds = BoundingBox()
        for point in lines { bounds.formUnion(point) }
        mesh.parts.replaceAll([.init(indexCount: indices.count, topology: .line, bounds: bounds)])

        let pixels = (0...255).flatMap { Array(repeating: UInt8($0), count: 4) }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: 256, height: 1, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: 1024, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw CocoaError(.fileReadCorruptFile) }
        let texture = try TextureResource(image: image, options: .init(semantic: .color, mipmapsMode: .none))
        var material = HouseScene.unlit(.white, opacity: 0.05, depth: false)
        material.color = .init(tint: .white, texture: .init(texture))
        entity = ModelEntity(mesh: try MeshResource(from: mesh), materials: [material])
    }

    func update(camera: CameraView, size: CGSize, fieldOfView: Float, faded: Bool) {
        guard size.width > 0, size.height > 0, faded || !uniform else { return }
        uniform = !faded
        let fade = GridFade(camera: camera, size: size, fieldOfView: fieldOfView)
        mesh.withUnsafeMutableBytes(bufferIndex: 1) { raw in
            let uv = raw.bindMemory(to: SIMD2<Float>.self)
            for i in points.indices {
                let alpha = faded ? fade.opacity(at: points[i]) : 1
                uv[i] = [(alpha * 255 + 0.5) / 256, 0.5]
            }
        }
    }
}
