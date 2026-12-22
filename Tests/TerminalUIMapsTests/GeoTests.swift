import Foundation
import TerminalUI
import Testing
@testable import TerminalUIMaps

private func isClose(_ first: Double, _ second: Double, within tolerance: Double = 1e-9) -> Bool {
    abs(first - second) <= tolerance
}

@Suite struct WebMercatorTests {
    @Test func nullIslandIsTheMiddleOfTheWorld() {
        let point = WebMercator.project(GeoCoordinate(latitude: 0, longitude: 0))
        #expect(isClose(point.x, 0.5))
        #expect(isClose(point.y, 0.5))
    }

    @Test func theLatitudeLimitIsTheWorldsTopEdge() {
        let top = WebMercator.project(GeoCoordinate(latitude: WebMercator.maximumLatitude, longitude: -180))
        #expect(isClose(top.x, 0))
        #expect(isClose(top.y, 0, within: 1e-12))
        let bottom = WebMercator.project(GeoCoordinate(latitude: -WebMercator.maximumLatitude, longitude: 180))
        #expect(isClose(bottom.y, 1, within: 1e-12))
    }

    @Test func latitudesBeyondTheLimitClamp() {
        let pole = WebMercator.project(GeoCoordinate(latitude: 90, longitude: 0))
        #expect(pole.y.isFinite)
        #expect(isClose(pole.y, 0, within: 1e-12))
    }

    @Test(arguments: [(39.4758, -8.3357), (51.5007, -0.1246), (-33.8568, 151.2153), (64.1466, -21.9426)])
    func unprojectInvertsProject(latitude: Double, longitude: Double) {
        let back = WebMercator.unproject(WebMercator.project(GeoCoordinate(latitude: latitude, longitude: longitude)))
        #expect(isClose(back.latitude, latitude))
        #expect(isClose(back.longitude, longitude))
    }

    @Test func aMidpointIsHalfwayAlong() throws {
        let line = [GeoCoordinate(latitude: 0, longitude: 0), GeoCoordinate(latitude: 0, longitude: 2),
                    GeoCoordinate(latitude: 0, longitude: 4)]
        let middle = try #require(WebMercator.midpoint(of: line))
        #expect(isClose(middle.longitude, 2))
        #expect(WebMercator.midpoint(of: []) == nil)
    }
}

@Suite struct TileIDTests {
    @Test func theTileOfConstancia() {
        let tile = TileID(containing: GeoCoordinate(latitude: 39.4758, longitude: -8.3357), zoom: 14)
        #expect(tile == TileID(zoom: 14, x: 7812, y: 6233))
    }

    @Test func parentsAndChildrenAreInverse() throws {
        let tile = TileID(zoom: 14, x: 7812, y: 6233)
        let parent = try #require(tile.parent)
        #expect(parent == TileID(zoom: 13, x: 3906, y: 3116))
        #expect(parent.children.contains(tile))
        #expect(Set(parent.children.compactMap(\.parent)) == [parent])
        #expect(TileID(zoom: 0, x: 0, y: 0).parent == nil)
        #expect(tile.ancestor(atZoom: 10) == TileID(zoom: 10, x: 488, y: 389))
    }

    @Test func aChildsBoundsLieInItsParents() throws {
        let tile = TileID(zoom: 5, x: 15, y: 12)
        for child in tile.children {
            #expect(tile.bounds.contains(child.bounds.center))
        }
    }

    @Test func validityChecksTheGrid() {
        #expect(TileID(zoom: 2, x: 3, y: 3).isValid)
        #expect(!TileID(zoom: 2, x: 4, y: 0).isValid)
        #expect(!TileID(zoom: -1, x: 0, y: 0).isValid)
    }

    @Test func coveringATileBoxGivesThatTile() {
        let tile = TileID(zoom: 9, x: 200, y: 180)
        let inset = tile.bounds
        let small = GeoRect(south: inset.south + 0.01, west: inset.west + 0.01,
                            north: inset.north - 0.01, east: inset.east - 0.01)
        #expect(TileID.covering(small, zoom: 9) == [tile])
        #expect(TileID.covering(small, zoom: 10).count == 4)
        #expect(TileID.count(covering: small, zoom: 10) == 4)
    }

    @Test func coveringTheWorld() {
        #expect(TileID.covering(TileSourceInfo.world, zoom: 0) == [TileID(zoom: 0, x: 0, y: 0)])
        #expect(TileID.count(covering: TileSourceInfo.world, zoom: 3) == 64)
    }

    @Test func tilePointsRoundTrip() {
        let tile = TileID(zoom: 14, x: 7812, y: 6233)
        let middle = tile.coordinate(of: TilePoint(x: 2048, y: 2048), extent: 4096)
        #expect(tile.bounds.contains(middle))
        #expect(tile.tilePoint(for: middle, extent: 4096) == TilePoint(x: 2048, y: 2048))
    }
}

@Suite struct MapCameraTests {
    let viewport = DotSize(columns: 80, rows: 24)

    @Test func aViewportIsMeasuredInBrailleDots() {
        #expect(viewport == DotSize(width: 160, height: 96))
    }

    @Test func theCentreIsTheMiddleOfTheViewport() throws {
        let camera = MapCamera(center: GeoCoordinate(latitude: 39.47, longitude: -8.33), zoom: 13.5)
        let point = try #require(camera.screenPoint(for: camera.center, in: viewport))
        #expect(isClose(point.x, 80))
        #expect(isClose(point.y, 48))
    }

    @Test func screenAndGeoRoundTrip() throws {
        let camera = MapCamera(center: GeoCoordinate(latitude: 51.5, longitude: -0.12), zoom: 12.25)
        let point = DotPoint(x: 13, y: 71)
        let coordinate = camera.coordinate(at: point, in: viewport)
        let back = try #require(camera.screenPoint(for: coordinate, in: viewport))
        #expect(isClose(back.x, point.x, within: 1e-6))
        #expect(isClose(back.y, point.y, within: 1e-6))
    }

    @Test func oneZoomLevelDoublesTheScale() {
        let camera = MapCamera(center: GeoCoordinate(latitude: 0, longitude: 0), zoom: 3)
        #expect(camera.dotsPerWorld == 256 * 8)
        #expect(camera.zoomed(by: 1).dotsPerWorld == 256 * 16)
    }

    @Test func zoomIsClampedToItsRange() {
        var camera = MapCamera(center: GeoCoordinate(latitude: 0, longitude: 0), zoom: 40, zoomRange: 0...18)
        #expect(camera.zoom == 18)
        camera.zoom = -3
        #expect(camera.zoom == 0)
    }

    @Test func panningFollowsTheDrag() {
        let camera = MapCamera(center: GeoCoordinate(latitude: 10, longitude: 10), zoom: 8)
        let east = camera.coordinate(at: DotPoint(x: 100, y: 48), in: viewport)
        let panned = camera.panned(byDotsX: -20, y: 0)
        #expect(isClose(panned.center.longitude, east.longitude, within: 1e-9))
        #expect(isClose(panned.center.latitude, 10, within: 1e-9))
    }

    @Test func panningAcrossTheAntimeridianWraps() {
        let camera = MapCamera(center: GeoCoordinate(latitude: 0, longitude: 179.9), zoom: 6)
        let panned = camera.panned(byDotsX: -1_000, y: 0)
        #expect(isClose(panned.center.longitude, 179.9 + 1_000.0 / 16_384 * 360 - 360, within: 1e-9))
    }

    @Test func zoomingAboutAPointKeepsItStill() throws {
        let camera = MapCamera(center: GeoCoordinate(latitude: 39.47, longitude: -8.33), zoom: 12)
        let anchor = DotPoint(x: 30, y: 20)
        let under = camera.coordinate(at: anchor, in: viewport)
        let zoomed = camera.zoomed(by: 1.5, about: anchor, in: viewport)
        #expect(zoomed.zoom == 13.5)
        let after = try #require(zoomed.screenPoint(for: under, in: viewport))
        #expect(isClose(after.x, anchor.x, within: 1e-6))
        #expect(isClose(after.y, anchor.y, within: 1e-6))
    }

    @Test func coveringTilesStartAtTheCentre() {
        let camera = MapCamera(center: TileID(zoom: 14, x: 7812, y: 6233).bounds.center, zoom: 14.7)
        let tiles = camera.coveringTiles(in: DotSize(width: 600, height: 600), sourceZoomRange: 0...14)
        #expect(tiles.first == TileID(zoom: 14, x: 7812, y: 6233))
        #expect(tiles.allSatisfy { $0.zoom == 14 })
        #expect(Set(tiles).count == tiles.count)
        #expect(tiles.count == 9)
    }

    @Test func aWorldWideViewHasEveryTileOnce() {
        let camera = MapCamera(center: GeoCoordinate(latitude: 0, longitude: 0), zoom: 0)
        let tiles = camera.coveringTiles(in: DotSize(width: 2_000, height: 2_000))
        #expect(tiles == [TileID(zoom: 0, x: 0, y: 0)])
    }

    @Test func fittingARectShowsAllOfIt() {
        let rect = GeoRect(south: 39.4, west: -8.4, north: 39.5, east: -8.2)
        let camera = MapCamera.fitting(rect, in: viewport)
        let visible = camera.visibleRect(in: viewport)
        #expect(visible.south <= rect.south + 1e-9 && visible.north >= rect.north - 1e-9)
        #expect(visible.west <= rect.west + 1e-9 && visible.east >= rect.east - 1e-9)
    }
}

/// A box across the antimeridian keeps `west` at most `east` by letting
/// `east` run past 180: 170 to 190 is 170° E to 170° W.
@Suite("Across the antimeridian")
struct AntimeridianTests {
    private let size = CanvasSize(width: 80, height: 24)
    private let fiji = GeoCoordinate(latitude: -17, longitude: 179.9)
    private let across = GeoRect(south: -20, west: 170, north: -10, east: 190)

    private func at(_ longitude: Double, latitude: Double = -15) -> GeoCoordinate {
        GeoCoordinate(latitude: latitude, longitude: longitude)
    }

    @Test(arguments: [180.0, -180, 179.9, -179.9])
    func aViewAcrossItIsItsOwnRegion(longitude: Double) {
        let camera = MapCamera(center: at(longitude, latitude: -17), zoom: 6)
        let region = camera.visibleRegion(in: size)
        let same = MapCamera(center: at(0, latitude: -17), zoom: 6).visibleRegion(in: size)
        #expect(isClose(region.east - region.west, same.east - same.west), "\(region)")
        #expect((-180..<180).contains(region.west) && region.east > 180)
        for inside in [longitude, 179.99, -179.99] { #expect(region.contains(at(inside, latitude: -17))) }
        #expect(!region.contains(at(0, latitude: -17)))
        #expect(isClose(region.center.latitude, camera.center.latitude, within: 0.5))
        #expect(GeoMeasure.distance(region.center, at(longitude, latitude: region.center.latitude)) < 1)
    }

    @Test func aViewShortOfItIsAsItWas() {
        let region = MapCamera(center: GeoCoordinate(latitude: 0, longitude: -170), zoom: 8).visibleRegion(in: size)
        #expect(region.west > -180 && region.east < -160)
        let world = MapCamera(center: fiji, zoom: 0).visibleRegion(in: CanvasSize(width: 200, height: 60))
        #expect(world.west == -180 && world.east == 180)
    }

    @Test func aBoxAcrossItHoldsAndMeetsWhatIsOnEitherSide() {
        #expect(across.contains(at(175)) && across.contains(at(-175)) && across.contains(at(180)))
        #expect(!across.contains(at(-165)) && !across.contains(at(165)) && !across.contains(at(0)))
        #expect(across.center == at(180))
        #expect(across.southWest == GeoCoordinate(latitude: -20, longitude: 170))
        #expect(across.northEast == GeoCoordinate(latitude: -10, longitude: -170))
        let samoa = GeoRect(south: -15, west: -175, north: -12, east: -171)
        let zealand = GeoRect(south: -12, west: 165, north: -11, east: 172)
        for box in [samoa, zealand] {
            #expect(across.intersects(box) && box.intersects(across))
        }
        #expect(!across.intersects(GeoRect(south: -20, west: -160, north: -10, east: 160)))
    }

    @Test func aUnionGoesTheShortWayRound() throws {
        let box = try #require(GeoRect(covering: [at(178), at(-178), at(179)]))
        #expect(box == GeoRect(south: -15, west: 178, north: -15, east: 182))
        #expect(try #require(GeoRect(covering: [at(-178), at(178)])) == box)
        #expect(try #require(GeoRect(covering: [at(-80), at(80)])) == GeoRect(south: -15, west: -80, north: -15, east: 80))
        #expect(TileSourceInfo.world.union(across) == TileSourceInfo.world)
        let camera = MapCamera.fitting(box, in: size)
        #expect(isClose(abs(camera.center.longitude), 180), "\(camera.center)")
        #expect(camera.zoom > 5)
    }

    @Test func itsTilesAreTheOnesInView() {
        let camera = MapCamera(center: fiji, zoom: 8)
        let region = camera.visibleRegion(in: size)
        let tiles = TileID.covering(region, zoom: 8)
        #expect(Set(tiles) == Set(camera.coveringTiles(in: MapRenderer.viewport(for: size))))
        #expect(Set(tiles.map(\.x)).isSuperset(of: [0, 255]))
        #expect(RegionDownloader.tileCount(for: region, zoomRange: 8...8) == tiles.count)
        #expect(tiles.allSatisfy { $0.bounds.intersects(region) })
    }

    @Test func aSearchPrefersTheSideWithMostOfTheView() throws {
        let search = NominatimSearch(userAgent: testUserAgent, transport: StubTransport { _ in .json("[]") })
        func viewbox(_ region: GeoRect) throws -> String? {
            let url = try #require(search.searchURL(for: "x", near: region))
            return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .first { $0.name == "viewbox" }?.value
        }
        // Nominatim holds a viewbox's longitudes to ±180 and puts the
        // smaller first, so one box cannot cross.
        #expect(try viewbox(GeoRect(south: -20, west: 178, north: -10, east: 190)) == "-180.0,-10.0,-170.0,-20.0")
        #expect(try viewbox(GeoRect(south: -20, west: 170, north: -10, east: 182)) == "170.0,-10.0,180.0,-20.0")
        #expect(try viewbox(GeoRect(south: 1, west: 2, north: 3, east: 4)) == "2.0,3.0,4.0,1.0")
    }

    @Test func theNearestPlaceMayBeAcrossIt() {
        let places = [Place(name: "Store", kind: "shop", coordinate: at(170)),
                      Place(name: "Store", kind: "shop", coordinate: at(-179))]
        let found = PlaceMatcher(places: places).search("store", near: GeoRect(south: -16, west: 178, north: -14, east: 181))
        #expect(found.first?.coordinate == at(-179))
    }

    /// A track, a route and the camera following one all go between two
    /// points, and went round the world the other way.
    @Test func aWayAcrossItTakesTheShortWayRound() throws {
        let west = at(179.9), east = at(-179.9)
        #expect(GeoMeasure.distance(GeoMeasure.interpolate(west, east, fraction: 0.5), at(180)) < 1)
        for (start, end) in [(west, east), (east, west)] {
            let quarter = GeoMeasure.interpolate(start, end, fraction: 0.25)
            #expect(isClose(abs(quarter.longitude), 179.95) && quarter.longitude * start.longitude > 0, "\(quarter)")
            #expect(GeoMeasure.distance(GeoMeasure.interpolate(start, end, fraction: 1), end) < 1)
        }
        let line = RouteLine([west, east])
        #expect(GeoMeasure.distance(line.coordinate(atDistance: line.length / 2), at(180)) < 10)
        let replayed = try #require(TrackTimeline(points: [west, east], offsets: [0, 10]).sample(at: 5))
        #expect(GeoMeasure.distance(replayed.coordinate, at(180)) < 1)
        #expect(GeoMeasure.interpolate(at(-80), at(80), fraction: 0.5) == at(0))
    }

    @Test func streetImageryIsAskedForLongitudesThereAre() async throws {
        let transport = StubTransport { _ in .json(#"{"type":"FeatureCollection","features":[]}"#) }
        _ = try await PanoramaxImagery(transport: transport).images(near: GeoCoordinate(latitude: 0, longitude: 179.9999),
                                                                    within: 60)
        let url = try #require(transport.requests.first?.url)
        let box = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name == "bbox" }?.value).split(separator: ",").compactMap { Double($0) }
        #expect(box.count == 4 && box[0] > 179 && box[2] == 180)
    }
}
