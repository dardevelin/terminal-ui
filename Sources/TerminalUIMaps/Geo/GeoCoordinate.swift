/// A point on the WGS 84 ellipsoid, in degrees: latitude positive north,
/// longitude positive east.
public struct GeoCoordinate: Sendable, Hashable, Codable {
    /// Degrees north of the equator, −90 ... 90; negative south.
    public var latitude: Double
    /// Degrees east of the prime meridian; negative west.
    public var longitude: Double

    /// The point at `latitude` and `longitude`, in degrees, taken as given.
    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// The same point with its longitude brought into −180 ..< 180.
    public var normalized: GeoCoordinate {
        GeoCoordinate(latitude: latitude, longitude: GeoCoordinate.wrappedLongitude(longitude))
    }

    static func wrappedLongitude(_ longitude: Double) -> Double {
        let span = Degrees.fullTurn
        var wrapped = (longitude + Degrees.halfTurn).truncatingRemainder(dividingBy: span)
        if wrapped < 0 { wrapped += span }
        return wrapped - Degrees.halfTurn
    }
}

/// Angles a longitude wraps over.
enum Degrees {
    static let fullTurn = 360.0
    static let halfTurn = 180.0
}

extension GeoCoordinate {
    /// The great-circle distance to `other`, in metres, on a sphere of the
    /// Earth's mean radius (IUGG): within half a percent of the ellipsoid's.
    public func distance(to other: GeoCoordinate) -> Double {
        GeoMeasure.distance(self, other)
    }

    /// The initial bearing of the great circle to `other`, degrees
    /// clockwise from north, 0 ..< 360.
    public func bearing(to other: GeoCoordinate) -> Double {
        GeoMeasure.bearing(self, other)
    }
}

/// A latitude/longitude box. `west` is at most `east`, and a box across the
/// antimeridian has an `east` past 180: 170 to 190 runs from 170° E to
/// 170° W, twenty degrees, where −170 to 170 is the rest of the world.
/// ``contains(_:)`` and ``intersects(_:)`` take a longitude and the same one
/// a turn away as one place.
public struct GeoRect: Sendable, Hashable, Codable {
    /// The southern edge's latitude, in degrees.
    public var south: Double
    /// The western edge's longitude, in degrees.
    public var west: Double
    /// The northern edge's latitude, in degrees.
    public var north: Double
    /// The eastern edge's longitude, in degrees; past 180 for a box across
    /// the antimeridian.
    public var east: Double

    /// The box spanned by two corners, whichever way round they are given.
    public init(south: Double, west: Double, north: Double, east: Double) {
        self.south = min(south, north)
        self.north = max(south, north)
        self.west = min(west, east)
        self.east = max(west, east)
    }

    /// The box running east from `west` to `east`, longitudes counted on
    /// past ±180 as a map scrolls: brought to a `west` in −180 ..< 180, and
    /// to the whole world once it goes all the way round.
    init(south: Double, unwrappedWest west: Double, north: Double, unwrappedEast east: Double) {
        guard east - west < Degrees.fullTurn else {
            self.init(south: south, west: -Degrees.halfTurn, north: north, east: Degrees.halfTurn)
            return
        }
        let turns = ((west + Degrees.halfTurn) / Degrees.fullTurn).rounded(.down) * Degrees.fullTurn
        self.init(south: south, west: west - turns, north: north, east: east - turns)
    }

    /// The smallest box holding every coordinate, or nil for none; across
    /// the antimeridian where that is the shorter way round.
    public init?(covering coordinates: some Sequence<GeoCoordinate>) {
        var iterator = coordinates.makeIterator()
        guard let first = iterator.next() else { return nil }
        var box = GeoRect(south: first.latitude, west: first.longitude,
                          north: first.latitude, east: first.longitude)
        while let next = iterator.next() {
            box = box.union(GeoRect(south: next.latitude, west: next.longitude,
                                    north: next.latitude, east: next.longitude))
        }
        self = box
    }

    /// The south-west corner.
    public var southWest: GeoCoordinate { GeoCoordinate(latitude: south, longitude: west) }
    /// The north-east corner.
    public var northEast: GeoCoordinate { GeoCoordinate(latitude: north, longitude: GeoRect.within180(east)) }
    /// The point midway between the edges, in degrees of each.
    public var center: GeoCoordinate {
        GeoCoordinate(latitude: (south + north) / 2, longitude: GeoRect.within180((west + east) / 2))
    }

    private static func within180(_ longitude: Double) -> Double {
        longitude > Degrees.halfTurn ? longitude - Degrees.fullTurn : longitude
    }

    /// The box, or, of one across the antimeridian, the part on the side
    /// that holds most of it: for a service whose boxes stop at ±180.
    var onOneSide: GeoRect {
        guard east > Degrees.halfTurn else { return self }
        return Degrees.halfTurn - west >= east - Degrees.halfTurn
            ? GeoRect(south: south, west: west, north: north, east: Degrees.halfTurn)
            : GeoRect(south: south, west: -Degrees.halfTurn, north: north, east: east - Degrees.fullTurn)
    }

    /// The turns a longitude is looked for at: its own, and the ones either
    /// side.
    private static let turns = [0, Degrees.fullTurn, -Degrees.fullTurn]

    /// Whether `coordinate` lies inside the box or on its edge.
    public func contains(_ coordinate: GeoCoordinate) -> Bool {
        (south...north).contains(coordinate.latitude)
            && GeoRect.turns.contains { (west...east).contains(coordinate.longitude + $0) }
    }

    /// Whether the two boxes overlap or touch.
    public func intersects(_ other: GeoRect) -> Bool {
        south <= other.north && other.south <= north
            && GeoRect.turns.contains { west <= other.east + $0 && other.west + $0 <= east }
    }

    /// The smallest box holding both, across the antimeridian where that is
    /// the shorter way round.
    public func union(_ other: GeoRect) -> GeoRect {
        var (west, east) = (min(west, other.west), max(east, other.east))
        for turn in GeoRect.turns {
            let (left, right) = (min(self.west, other.west + turn), max(self.east, other.east + turn))
            if right - left < east - west { (west, east) = (left, right) }
        }
        return GeoRect(south: min(south, other.south), unwrappedWest: west,
                       north: max(north, other.north), unwrappedEast: east)
    }
}
