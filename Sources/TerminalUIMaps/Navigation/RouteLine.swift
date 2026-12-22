import Foundation

/// A point on a route line: where a position projects onto it.
struct RouteLinePosition: Sendable, Equatable {
    /// The index of the segment, from point `segment` to `segment + 1`.
    var segment: Int
    /// Metres along the line from its start.
    var distanceAlong: Double
    /// How far the position projected lies from the line, in metres.
    var offset: Double
    /// The point on the line.
    var coordinate: GeoCoordinate
    /// The line's bearing there, degrees clockwise from north.
    var bearing: Double
}

/// A route's path measured for navigation: each point's distance from the
/// start, on a local plane in metres, so a fix projects onto it as onto a
/// polyline on paper.
struct RouteLine: Sendable, Equatable {
    let coordinates: [GeoCoordinate]
    /// Metres from the start to each point.
    let cumulative: [Double]
    private let plane: LocalPlane
    private let points: [Planar]

    private struct Planar: Sendable, Equatable {
        var east: Double
        var north: Double
    }

    init(_ coordinates: [GeoCoordinate]) {
        self.coordinates = coordinates
        plane = LocalPlane(reference: coordinates.first ?? GeoCoordinate(latitude: 0, longitude: 0))
        let plane = plane
        points = coordinates.map { coordinate in
            let point = plane.point(coordinate)
            return Planar(east: point.east, north: point.north)
        }
        var total = 0.0
        var cumulative: [Double] = []
        for (index, point) in points.enumerated() {
            if index > 0 {
                let previous = points[index - 1]
                total += ((point.east - previous.east) * (point.east - previous.east)
                    + (point.north - previous.north) * (point.north - previous.north)).squareRoot()
            }
            cumulative.append(total)
        }
        self.cumulative = cumulative
    }

    /// The line's length in metres.
    var length: Double { cumulative.last ?? 0 }

    /// What matching a position to a stretch of the line costs beyond its
    /// distance from it, in metres, from the stretch's bearing and where it
    /// lies: it can, say, discourage one heading against the traveller's
    /// course.
    typealias Penalty = (_ segmentBearing: Double, _ distanceAlong: Double) -> Double

    /// The nearest point of the line to `coordinate` on a segment that ends
    /// at or after `minimumDistance` along it, the cost of each candidate
    /// raised by `penalty`. Nil for a line of fewer than two points.
    func project(_ coordinate: GeoCoordinate, from minimumDistance: Double = 0,
                 penalty: Penalty = { _, _ in 0 }) -> RouteLinePosition? {
        candidates(for: coordinate, from: minimumDistance, penalty: penalty).min { $0.cost < $1.cost }?.position
    }

    /// Each time the line goes by `coordinate` at a cost of at most
    /// `maximumCost`, in order: the nearest point of each stretch that stays
    /// that near. A route that comes back along a street, or ends where it
    /// began, goes by a place more than once.
    func passes(by coordinate: GeoCoordinate, from minimumDistance: Double = 0, within maximumCost: Double,
                penalty: Penalty = { _, _ in 0 }) -> [RouteLinePosition] {
        var passes: [Candidate] = []
        // Whether the line has stayed near since the last pass's segment. A
        // segment is furthest from a point at one of its ends, so it has if
        // the point between two segments is near.
        var isSamePass = false
        for candidate in candidates(for: coordinate, from: minimumDistance, penalty: penalty) {
            let isNear = candidate.cost <= maximumCost
            if isNear, !isSamePass {
                passes.append(candidate)
            } else if isNear, let nearest = passes.last, candidate.cost < nearest.cost {
                passes[passes.count - 1] = candidate
            }
            isSamePass = isNear && candidate.endOffset <= maximumCost
        }
        return passes.map(\.position)
    }

    /// The nearest point of one segment to a position.
    private struct Candidate {
        var position: RouteLinePosition
        var cost: Double
        /// How far the segment's end lies from the position, in metres.
        var endOffset: Double
    }

    /// The nearest point of every segment that ends at or after
    /// `minimumDistance`, no further back than that, in order.
    private func candidates(for coordinate: GeoCoordinate, from minimumDistance: Double,
                            penalty: Penalty) -> [Candidate] {
        guard points.count >= 2 else { return [] }
        let target = plane.point(coordinate)
        func offset(east: Double, north: Double) -> Double {
            ((target.east - east) * (target.east - east) + (target.north - north) * (target.north - north)).squareRoot()
        }
        var candidates: [Candidate] = []
        for segment in 0..<(points.count - 1) where cumulative[segment + 1] >= minimumDistance {
            let start = points[segment], end = points[segment + 1]
            let deltaEast = end.east - start.east, deltaNorth = end.north - start.north
            let lengthSquared = deltaEast * deltaEast + deltaNorth * deltaNorth
            guard lengthSquared > 0 else { continue }
            var fraction = ((target.east - start.east) * deltaEast + (target.north - start.north) * deltaNorth)
                / lengthSquared
            fraction = min(max(fraction, 0), 1)
            let along = cumulative[segment] + fraction * lengthSquared.squareRoot()
            if along < minimumDistance {
                fraction = (minimumDistance - cumulative[segment]) / lengthSquared.squareRoot()
            }
            let footEast = start.east + deltaEast * fraction, footNorth = start.north + deltaNorth * fraction
            let bearing = GeoMeasure.normalizedBearing(GeoMeasure.degrees(atan2(deltaEast, deltaNorth)))
            let position = RouteLinePosition(segment: segment,
                                             distanceAlong: cumulative[segment] + fraction * lengthSquared.squareRoot(),
                                             offset: offset(east: footEast, north: footNorth),
                                             coordinate: plane.coordinate(east: footEast, north: footNorth),
                                             bearing: bearing)
            candidates.append(Candidate(position: position,
                                        cost: position.offset + penalty(bearing, position.distanceAlong),
                                        endOffset: offset(east: end.east, north: end.north)))
        }
        return candidates
    }

    /// The point `distance` metres along the line, held to its ends.
    func coordinate(atDistance distance: Double) -> GeoCoordinate {
        guard let first = coordinates.first else { return GeoCoordinate(latitude: 0, longitude: 0) }
        guard coordinates.count > 1, distance > 0 else { return first }
        guard distance < length else { return coordinates[coordinates.count - 1] }
        let segment = self.segment(atDistance: distance)
        let span = cumulative[segment + 1] - cumulative[segment]
        let fraction = span > 0 ? (distance - cumulative[segment]) / span : 0
        return GeoMeasure.interpolate(coordinates[segment], coordinates[segment + 1], fraction: fraction)
    }

    /// The bearing of the line from `from` metres along it to `to`.
    func bearing(from: Double, to: Double) -> Double? {
        let start = coordinate(atDistance: from), end = coordinate(atDistance: to)
        guard GeoMeasure.distance(start, end) > 0 else { return nil }
        return GeoMeasure.bearing(start, end)
    }

    /// The line split at `distance` along it: the part travelled, ending
    /// at that point, and the part ahead, beginning there.
    func split(atDistance distance: Double) -> (travelled: [GeoCoordinate], ahead: [GeoCoordinate]) {
        guard coordinates.count > 1 else { return ([], coordinates) }
        let clamped = min(max(distance, 0), length)
        let segment = self.segment(atDistance: clamped)
        let point = coordinate(atDistance: clamped)
        return (Array(coordinates[...segment]) + [point], [point] + Array(coordinates[(segment + 1)...]))
    }

    private func segment(atDistance distance: Double) -> Int {
        var low = 0, high = coordinates.count - 2
        while low < high {
            let middle = (low + high + 1) / 2
            if cumulative[middle] <= distance { low = middle } else { high = middle - 1 }
        }
        return low
    }
}
