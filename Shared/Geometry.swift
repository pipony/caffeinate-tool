import CoreGraphics

extension CGMutablePath {
    /// 用圆角连接各顶点组成闭合多边形。
    /// `tangents[i]` 是第 i 个顶点上圆角起点到顶点的距离（0 表示直角）。
    func addRoundedPolygon(_ points: [CGPoint], tangents: [CGFloat]) {
        let count = points.count
        guard count >= 3, tangents.count == count else { return }

        // 顶点 index 的圆角终点：沿"顶点 → 下一个顶点"方向、距顶点 tangent 处
        func corner(_ index: Int) -> (vertex: CGPoint, tangent: CGFloat, end: CGPoint, interiorAngle: CGFloat) {
            let vertex = points[index]
            let toPrevious = points[(index + count - 1) % count] - vertex
            let toNext = points[(index + 1) % count] - vertex
            let tangent = min(tangents[index], toPrevious.length / 2, toNext.length / 2)
            let angle = acos(min(max(toPrevious.unit.dot(toNext.unit), -1), 1))
            return (vertex, tangent, vertex + toNext.unit * tangent, angle)
        }

        move(to: corner(count - 1).end)
        for index in 0..<count {
            let (vertex, tangent, end, interiorAngle) = corner(index)
            // 共线或直角：直接连线
            guard tangent > 0, interiorAngle < .pi - 0.001, interiorAngle > 0.001 else {
                addLine(to: vertex)
                continue
            }
            // addArc 的 radius 是圆弧的真实半径；按内角换算成"圆角起点到顶点距离 = tangent"对应的半径
            addArc(tangent1End: vertex, tangent2End: end, radius: tangent * tan(interiorAngle / 2))
        }
        closeSubpath()
    }
}

private extension CGPoint {
    static func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
    static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
    static func * (point: CGPoint, scale: CGFloat) -> CGPoint { CGPoint(x: point.x * scale, y: point.y * scale) }

    var length: CGFloat { hypot(x, y) }
    var unit: CGPoint { length > 0 ? self * (1 / length) : .zero }
    func dot(_ other: CGPoint) -> CGFloat { x * other.x + y * other.y }
}
