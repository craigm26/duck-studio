import SwiftUI
import RealityKit
import StudioKit

/// Draws a Duck skate place: the ground, the trees, the buildings and the
/// skyline, the toy course's legs, and the things of a playground, a backyard
/// or a living room at their real sizes.
///
/// WHERE THINGS GO IS `DuckSkate.scenery`, in the course's own frame; this
/// file only turns those numbers into meshes. Ground, trees, buildings and
/// legs are each a handful of merged meshes (one per colour), because
/// RealityKit draws one entity with thousands of triangles far faster than
/// thousands of entities. The built places' furniture is ordinary entities:
/// there are a few dozen of them, not thousands.
@MainActor
enum SkateScenery {
    /// Ground (east, north, height) to RealityKit (x, y, -z).
    static func world(_ east: Double, _ north: Double, _ height: Double) -> SIMD3<Float> {
        SIMD3<Float>(Float(east), Float(height), Float(-north))
    }

    static func colour(_ rgb: (Double, Double, Double), _ alpha: CGFloat = 1) -> UIColor {
        UIColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: alpha)
    }

    static func matte(_ rgb: (Double, Double, Double), roughness: Float = 0.9) -> SimpleMaterial {
        SimpleMaterial(color: colour(rgb), roughness: .float(roughness), isMetallic: false)
    }

    static func build(_ scene: DuckSkate.Scenery) -> Entity {
        let root = Entity()
        addGround(scene, to: root)
        addTrees(scene.trees, to: root)
        addBlocks(scene.blocks, to: root)
        addPosts(scene.posts, to: root)
        for prop in scene.props {
            let entity = model(of: prop.kind)
            entity.position = world(prop.east, prop.north, prop.base)
            entity.orientation = simd_quatf(angle: Float(prop.yaw), axis: SIMD3<Float>(0, 1, 0))
            root.addChild(entity)
        }
        return root
    }

    // MARK: - ground

    private static func addGround(_ scene: DuckSkate.Scenery, to root: Entity) {
        var byCover: [DuckSkate.Cover: SkateQuads] = [:]
        for cell in scene.cells {
            let c = cell.corners.map { world($0.x, $0.y, $0.z) }
            byCover[cell.cover, default: SkateQuads()].add(c[0], c[1], c[2], c[3])
        }
        for (cover, quads) in byCover {
            let material = cover == .water
                ? SimpleMaterial(color: colour(cover.rgb), roughness: 0.15, isMetallic: false)
                : matte(cover.rgb)
            root.addChild(quads.entity(material))
        }
        // Beyond the surveyed square, the same ground running on to the horizon.
        let beyond: DuckSkate.Cover = scene.world == .livingRoom ? .floor : .lawn
        let plane = ModelEntity(mesh: .generatePlane(width: 3000, depth: 3000), materials: [matte(beyond.rgb)])
        plane.position = SIMD3<Float>(0, Float(scene.floor - 0.05), 0)
        root.addChild(plane)
    }

    // MARK: - trees

    /// A low-poly tree: a square trunk and an eight-sided crown with a point
    /// above and below. Three greens so a wood is not one flat colour.
    private static func addTrees(_ trees: [DuckSkate.Scenery.Tree], to root: Entity) {
        guard !trees.isEmpty else { return }
        var trunks = SkateQuads()
        var crowns = [SkateQuads(), SkateQuads(), SkateQuads()]
        for (i, tree) in trees.enumerated() {
            let base = world(tree.east, tree.north, tree.base)
            let h = Float(tree.height)
            let girth = max(h * 0.018, 0.12)
            trunks.box(centre: base + SIMD3(0, h * 0.3, 0), size: SIMD3(girth, h * 0.6, girth))
            let r = h * 0.3, mid = base + SIMD3(0, h * 0.62, 0)
            let top = mid + SIMD3(0, h * 0.36, 0), bottom = mid - SIMD3(0, h * 0.2, 0)
            let ring = (0..<8).map { k -> SIMD3<Float> in
                let a = Float(k) / 8 * 2 * .pi + Float(i)
                return mid + SIMD3(cos(a) * r, 0, sin(a) * r)
            }
            for k in 0..<8 {
                let a = ring[k], b = ring[(k + 1) % 8]
                crowns[i % 3].add(a, b, top, top)
                crowns[i % 3].add(b, a, bottom, bottom)
            }
        }
        root.addChild(trunks.entity(matte((0.38, 0.27, 0.18))))
        let greens: [(Double, Double, Double)] = [(0.27, 0.50, 0.24), (0.33, 0.58, 0.27), (0.22, 0.43, 0.22)]
        for (k, crown) in crowns.enumerated() { root.addChild(crown.entity(matte(greens[k]))) }
    }

    // MARK: - buildings

    private static func addBlocks(_ blocks: [DuckSkate.Scenery.Block], to root: Entity) {
        guard !blocks.isEmpty else { return }
        var near = SkateQuads(), far = SkateQuads()
        for block in blocks {
            let low = block.corners.map { world($0.x, $0.y, block.base) }
            let high = block.corners.map { world($0.x, $0.y, block.top) }
            var q = SkateQuads()
            for k in 0..<low.count {
                let j = (k + 1) % low.count
                q.add(low[k], low[j], high[j], high[k])
            }
            // The roof as a fan from its first corner.
            for k in 1..<(high.count - 1) { q.add(high[0], high[k], high[k + 1], high[k + 1]) }
            if block.far { far.append(q) } else { near.append(q) }
        }
        root.addChild(near.entity(matte((0.74, 0.70, 0.64))))
        // The skyline, a little hazed by the distance.
        root.addChild(far.entity(matte((0.66, 0.70, 0.78))))
    }

    /// The legs under the toy course: thin and black, like the page's ink.
    private static func addPosts(_ posts: [DuckSkate.Scenery.Post], to root: Entity) {
        guard !posts.isEmpty else { return }
        var legs = SkateQuads()
        for post in posts {
            let top = world(post.east, post.north, post.top), bottom = world(post.east, post.north, post.bottom)
            legs.box(centre: (top + bottom) / 2, size: SIMD3(0.035, top.y - bottom.y, 0.035))
        }
        root.addChild(legs.entity(UnlitMaterial(color: colour(DuckSkate.Look.Ink.ink.rgb))))
    }

    // MARK: - things, at their real sizes (metres)

    private static func part(_ size: SIMD3<Float>, _ at: SIMD3<Float>, _ rgb: (Double, Double, Double),
                             corner: Float = 0, to parent: Entity) {
        let e = ModelEntity(mesh: .generateBox(size: size, cornerRadius: corner), materials: [matte(rgb, roughness: 0.7)])
        e.position = at
        parent.addChild(e)
    }

    private static func disc(_ radius: Float, _ height: Float, _ at: SIMD3<Float>, _ rgb: (Double, Double, Double),
                             to parent: Entity) {
        // Eight sides, not `generateCylinder`: that is iOS 18 and the app runs on 17.
        var q = SkateQuads()
        q.prism(sides: 8, radius: radius, height: height)
        let e = q.entity(matte(rgb, roughness: 0.6))
        e.position = at
        parent.addChild(e)
    }

    static func model(of kind: DuckSkate.Scenery.PropKind) -> Entity {
        let e = Entity()
        let red = (0.86, 0.26, 0.22), blue = (0.22, 0.44, 0.78), yellow = (0.98, 0.80, 0.22)
        let steel = (0.62, 0.64, 0.66), wood = (0.62, 0.44, 0.28), white = (0.94, 0.93, 0.90)
        let green = (0.30, 0.55, 0.28), grey = (0.45, 0.45, 0.47), fabric = (0.36, 0.45, 0.58)
        switch kind {
        case .slide:
            // A ladder to a 1.5 m deck, and the chute down.
            for x in [-0.3, 0.3] as [Float] { part(SIMD3(0.06, 2.3, 0.06), SIMD3(-1.4, 1.15, x), steel, to: e) }
            part(SIMD3(0.7, 0.08, 0.7), SIMD3(-1.2, 1.5, 0), blue, to: e)
            let chute = ModelEntity(mesh: .generateBox(size: SIMD3(2.6, 0.06, 0.55), cornerRadius: 0.02),
                                    materials: [matte(yellow, roughness: 0.4)])
            chute.position = SIMD3(0.15, 0.8, 0)
            chute.orientation = simd_quatf(angle: -0.55, axis: SIMD3(0, 0, 1))
            e.addChild(chute)
        case .swings:
            for x in [-1.6, 1.6] as [Float] {
                for z in [-0.6, 0.6] as [Float] { part(SIMD3(0.07, 2.4, 0.07), SIMD3(x, 1.2, z * 0.6), red, to: e) }
            }
            part(SIMD3(3.3, 0.08, 0.08), SIMD3(0, 2.4, 0), red, to: e)
            for x in [-0.7, 0.7] as [Float] {
                for z in [-0.18, 0.18] as [Float] { part(SIMD3(0.015, 1.8, 0.015), SIMD3(x, 1.5, z), steel, to: e) }
                part(SIMD3(0.45, 0.04, 0.4), SIMD3(x, 0.6, 0), grey, to: e)
            }
        case .climbingFrame:
            for x in [-1.1, 1.1] as [Float] {
                for z in [-1.1, 1.1] as [Float] { part(SIMD3(0.07, 1.9, 0.07), SIMD3(x, 0.95, z), blue, to: e) }
            }
            for y in stride(from: 0.4, through: 1.9, by: 0.5) {
                part(SIMD3(2.2, 0.04, 0.04), SIMD3(0, Float(y), -1.1), yellow, to: e)
                part(SIMD3(2.2, 0.04, 0.04), SIMD3(0, Float(y), 1.1), yellow, to: e)
            }
            part(SIMD3(2.3, 0.08, 2.3), SIMD3(0, 1.9, 0), red, to: e)
        case .seesaw:
            part(SIMD3(0.3, 0.45, 0.3), SIMD3(0, 0.22, 0), steel, to: e)
            let board = ModelEntity(mesh: .generateBox(size: SIMD3(3.4, 0.06, 0.28)), materials: [matte(yellow)])
            board.position = SIMD3(0, 0.5, 0)
            board.orientation = simd_quatf(angle: 0.18, axis: SIMD3(0, 0, 1))
            e.addChild(board)
        case .springRider:
            part(SIMD3(0.08, 0.35, 0.08), SIMD3(0, 0.18, 0), steel, to: e)
            part(SIMD3(0.65, 0.35, 0.25), SIMD3(0, 0.55, 0), yellow, corner: 0.1, to: e)
            part(SIMD3(0.22, 0.25, 0.2), SIMD3(0.35, 0.8, 0), yellow, corner: 0.08, to: e)
        case .bench:
            part(SIMD3(1.7, 0.05, 0.45), SIMD3(0, 0.45, 0), wood, to: e)
            part(SIMD3(1.7, 0.4, 0.05), SIMD3(0, 0.7, -0.22), wood, to: e)
            for x in [-0.75, 0.75] as [Float] { part(SIMD3(0.06, 0.45, 0.45), SIMD3(x, 0.22, 0), (0.2, 0.22, 0.22), to: e) }
        case .bush:
            let b = ModelEntity(mesh: .generateSphere(radius: 0.6), materials: [matte(green)])
            b.position = SIMD3(0, 0.45, 0); b.scale = SIMD3(1.2, 0.8, 1.1)
            e.addChild(b)
        case .shed:
            part(SIMD3(2.6, 2.1, 2.2), SIMD3(0, 1.05, 0), (0.55, 0.62, 0.52), to: e)
            part(SIMD3(2.9, 0.12, 2.5), SIMD3(0, 2.2, 0), (0.30, 0.28, 0.27), to: e)
            part(SIMD3(0.05, 1.8, 0.9), SIMD3(1.31, 0.9, 0), white, to: e)
        case .grill:
            for x in [-0.25, 0.25] as [Float] { part(SIMD3(0.04, 0.8, 0.04), SIMD3(x, 0.4, 0), grey, to: e) }
            part(SIMD3(0.7, 0.3, 0.45), SIMD3(0, 0.95, 0), (0.12, 0.12, 0.13), corner: 0.1, to: e)
        case .parasol:
            part(SIMD3(1.0, 0.04, 1.0), SIMD3(0, 0.72, 0), white, to: e)
            part(SIMD3(0.04, 2.2, 0.04), SIMD3(0, 1.1, 0), grey, to: e)
            disc(1.3, 0.08, SIMD3(0, 2.2, 0), red, to: e)
            for x in [-0.7, 0.7] as [Float] { part(SIMD3(0.45, 0.45, 0.45), SIMD3(x, 0.23, 0), white, to: e) }
        case .gardenBed:
            part(SIMD3(2.6, 0.3, 1.0), SIMD3(0, 0.15, 0), wood, to: e)
            part(SIMD3(2.4, 0.08, 0.85), SIMD3(0, 0.3, 0), (0.36, 0.26, 0.18), to: e)
            for k in 0..<6 {
                let flower = ModelEntity(mesh: .generateSphere(radius: 0.12),
                                         materials: [matte(k % 2 == 0 ? red : yellow)])
                flower.position = SIMD3(Float(k) * 0.4 - 1.0, 0.45, Float(k % 2) * 0.3 - 0.15)
                e.addChild(flower)
            }
        case .trampoline:
            disc(1.8, 0.06, SIMD3(0, 0.8, 0), (0.12, 0.12, 0.14), to: e)
            disc(1.85, 0.03, SIMD3(0, 0.84, 0), blue, to: e)
            for k in 0..<6 {
                let a = Float(k) / 6 * 2 * .pi
                part(SIMD3(0.05, 0.8, 0.05), SIMD3(cos(a) * 1.7, 0.4, sin(a) * 1.7), steel, to: e)
            }
        case .lawnChair:
            part(SIMD3(0.55, 0.06, 0.55), SIMD3(0, 0.4, 0), white, to: e)
            part(SIMD3(0.06, 0.55, 0.55), SIMD3(-0.25, 0.7, 0), white, to: e)
            for x in [-0.22, 0.22] as [Float] {
                for z in [-0.22, 0.22] as [Float] { part(SIMD3(0.04, 0.4, 0.04), SIMD3(x, 0.2, z), white, to: e) }
            }
        case .sofa:
            part(SIMD3(0.9, 0.42, 2.1), SIMD3(0, 0.21, 0), fabric, corner: 0.06, to: e)
            part(SIMD3(0.22, 0.45, 2.1), SIMD3(-0.34, 0.62, 0), fabric, corner: 0.06, to: e)
            for z in [-1.0, 1.0] as [Float] { part(SIMD3(0.9, 0.25, 0.2), SIMD3(0, 0.55, z), fabric, corner: 0.06, to: e) }
            for z in [-0.48, 0.48] as [Float] { part(SIMD3(0.65, 0.12, 0.92), SIMD3(0.08, 0.48, z), (0.42, 0.52, 0.66), corner: 0.05, to: e) }
        case .armchair:
            part(SIMD3(0.85, 0.42, 0.85), SIMD3(0, 0.21, 0), (0.70, 0.46, 0.30), corner: 0.06, to: e)
            part(SIMD3(0.2, 0.5, 0.85), SIMD3(-0.33, 0.65, 0), (0.70, 0.46, 0.30), corner: 0.06, to: e)
        case .coffeeTable:
            part(SIMD3(1.1, 0.05, 0.6), SIMD3(0, 0.42, 0), wood, to: e)
            for x in [-0.5, 0.5] as [Float] {
                for z in [-0.25, 0.25] as [Float] { part(SIMD3(0.05, 0.42, 0.05), SIMD3(x, 0.21, z), wood, to: e) }
            }
            disc(0.045, 0.1, SIMD3(0.2, 0.5, 0.1), white, to: e)
        case .bookshelf:
            part(SIMD3(0.35, 2.0, 1.6), SIMD3(0, 1.0, 0), wood, to: e)
            for y in stride(from: 0.3, through: 1.8, by: 0.38) {
                for k in 0..<7 {
                    let tone: (Double, Double, Double) = [red, blue, yellow, green, white][(k + Int(y * 10)) % 5]
                    part(SIMD3(0.24, 0.28, 0.12), SIMD3(0.06, Float(y) + 0.14, Float(k) * 0.2 - 0.6), tone, to: e)
                }
            }
        case .floorLamp:
            disc(0.18, 0.03, SIMD3(0, 0.015, 0), grey, to: e)
            part(SIMD3(0.03, 1.55, 0.03), SIMD3(0, 0.78, 0), grey, to: e)
            disc(0.22, 0.28, SIMD3(0, 1.6, 0), (0.98, 0.92, 0.78), to: e)
        case .tvStand:
            part(SIMD3(0.45, 0.5, 1.6), SIMD3(0, 0.25, 0), (0.25, 0.22, 0.2), to: e)
            part(SIMD3(0.05, 0.69, 1.22), SIMD3(0, 0.9, 0), (0.06, 0.06, 0.07), to: e)  // a 55-inch screen
        case .pottedPlant:
            disc(0.17, 0.32, SIMD3(0, 0.16, 0), (0.72, 0.42, 0.28), to: e)
            let leaves = ModelEntity(mesh: .generateSphere(radius: 0.3), materials: [matte(green)])
            leaves.position = SIMD3(0, 0.6, 0); leaves.scale = SIMD3(0.9, 1.3, 0.9)
            e.addChild(leaves)
        case .kiddiePool:
            disc(1.0, 0.25, SIMD3(0, 0.125, 0), blue, to: e)
            disc(0.9, 0.22, SIMD3(0, 0.15, 0), (0.45, 0.75, 0.92), to: e)
        case .sandbox:
            part(SIMD3(2.4, 0.25, 2.4), SIMD3(0, 0.12, 0), wood, to: e)
            part(SIMD3(2.2, 0.22, 2.2), SIMD3(0, 0.13, 0), (0.92, 0.84, 0.64), to: e)
        case .cushion:
            part(SIMD3(0.65, 0.16, 0.65), SIMD3(0, 0.08, 0), (0.86, 0.50, 0.36), corner: 0.06, to: e)
        case .rug:
            part(SIMD3(3.0, 0.01, 2.0), SIMD3(0, 0.005, 0), (0.62, 0.30, 0.32), to: e)
            part(SIMD3(2.5, 0.012, 1.5), SIMD3(0, 0.006, 0), (0.80, 0.62, 0.42), to: e)
        }
        return e
    }
}

/// Quads gathered into one mesh. RealityKit draws one entity with ten
/// thousand triangles far faster than ten thousand entities.
struct SkateQuads {
    var positions: [SIMD3<Float>] = []
    var normals: [SIMD3<Float>] = []
    var indices: [UInt32] = []

    mutating func add(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>) {
        // BOTH FACES, because RealityKit culls back faces and which way a quad
        // faces depends on which side of the course it is on. Twice the
        // triangles is cheap; a course with invisible stretches is not. A
        // triangle is a quad whose last two corners are the same.
        let cross = simd_cross(b - a, c - a)
        let length = simd_length(cross)
        let n = length > 1e-9 ? cross / length : SIMD3<Float>(0, 1, 0)
        let base = UInt32(positions.count)
        positions += [a, b, c, d, a, b, c, d]
        normals += [n, n, n, n, -n, -n, -n, -n]
        indices += [base, base + 1, base + 2, base, base + 2, base + 3,
                    base + 4, base + 6, base + 5, base + 4, base + 7, base + 6]
    }

    /// An upright box: four sides and a top.
    mutating func box(centre: SIMD3<Float>, size: SIMD3<Float>) {
        let h = size / 2
        let p = [SIMD3(-h.x, -h.y, -h.z), SIMD3(h.x, -h.y, -h.z), SIMD3(h.x, -h.y, h.z), SIMD3(-h.x, -h.y, h.z),
                 SIMD3(-h.x, h.y, -h.z), SIMD3(h.x, h.y, -h.z), SIMD3(h.x, h.y, h.z), SIMD3(-h.x, h.y, h.z)].map { $0 + centre }
        add(p[0], p[1], p[5], p[4]); add(p[1], p[2], p[6], p[5])
        add(p[2], p[3], p[7], p[6]); add(p[3], p[0], p[4], p[7])
        add(p[4], p[5], p[6], p[7])
    }

    /// An upright prism centred on the origin: a cylinder with flat sides.
    mutating func prism(sides: Int, radius: Float, height: Float) {
        let ring = (0..<sides).map { k -> SIMD2<Float> in
            let a = Float(k) / Float(sides) * 2 * .pi
            return SIMD2(cos(a) * radius, sin(a) * radius)
        }
        let low = -height / 2, high = height / 2
        for k in 0..<sides {
            let a = ring[k], b = ring[(k + 1) % sides]
            add(SIMD3(a.x, low, a.y), SIMD3(b.x, low, b.y), SIMD3(b.x, high, b.y), SIMD3(a.x, high, a.y))
            add(SIMD3(0, high, 0), SIMD3(a.x, high, a.y), SIMD3(b.x, high, b.y), SIMD3(b.x, high, b.y))
            add(SIMD3(0, low, 0), SIMD3(b.x, low, b.y), SIMD3(a.x, low, a.y), SIMD3(a.x, low, a.y))
        }
    }

    mutating func append(_ other: SkateQuads) {
        let base = UInt32(positions.count)
        positions += other.positions
        normals += other.normals
        indices += other.indices.map { $0 + base }
    }

    func entity(_ material: some RealityKit.Material) -> Entity {
        guard !positions.isEmpty else { return Entity() }
        var descriptor = MeshDescriptor(name: "skate")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.primitives = .triangles(indices)
        guard let mesh = try? MeshResource.generate(from: [descriptor]) else { return Entity() }
        return ModelEntity(mesh: mesh, materials: [material])
    }
}
