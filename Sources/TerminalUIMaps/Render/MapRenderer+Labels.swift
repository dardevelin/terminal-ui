import TerminalUI

/// A point of interest the map drew — a café, a shop, a station — as a
/// tap on it hands it to ``MapView/onPointOfInterestTap(perform:)``.
public struct MapPointOfInterest: Sendable, Hashable {
    /// The name the map gave it.
    public var name: String
    /// The kind of place it is, which picks its glyph and colour.
    public var category: PointOfInterestCategory
    /// OpenMapTiles' `class` and `subclass`: "shop" and "jewelry",
    /// "restaurant" and "restaurant".
    public var featureClass: String
    /// OpenMapTiles' `subclass`, the finer kind; nil where the tile gives none.
    public var subclass: String?
    /// Where the point is.
    public var coordinate: GeoCoordinate
    /// The vector tile feature's id, which some sources tie to the map
    /// data's own (``FeatureIdentifiers``).
    var featureID: UInt64?
    /// How the source's feature ids name the map data's elements, as the
    /// source said when the point was drawn.
    var featureIdentifiers = FeatureIdentifiers.opaque
    /// The glyph's cell.
    var column: Int
    var row: Int
    /// The columns its name took on the glyph's row or beside it, nil
    /// where only the glyph found room.
    var nameColumns: Range<Int>?
    var nameRow: Int?

    init(name: String, category: PointOfInterestCategory, featureClass: String, subclass: String? = nil,
         featureID: UInt64? = nil, coordinate: GeoCoordinate, column: Int, row: Int,
         nameColumns: Range<Int>? = nil, nameRow: Int? = nil) {
        self.name = name
        self.category = category
        self.featureClass = featureClass
        self.subclass = subclass
        self.featureID = featureID
        self.coordinate = coordinate
        self.column = column
        self.row = row
        self.nameColumns = nameColumns
        self.nameRow = nameRow
    }

    /// Whether the cell at `column`, `row` is the glyph's or its name's.
    func contains(column: Int, row: Int) -> Bool {
        if column == self.column && row == self.row { return true }
        guard let nameColumns, let nameRow else { return false }
        return row == nameRow && nameColumns.contains(column)
    }
}

extension MapRenderer {
    /// The point of interest the last frame drew at a cell of the canvas —
    /// its glyph or its name — or nil.
    func pointOfInterest(atColumn column: Int, row: Int) -> MapPointOfInterest? {
        placedPointsOfInterest.first { $0.contains(column: column, row: row) }
    }

    private enum Glyphs {
        /// A marker's pin.
        static let marker = "●"
    }

    /// Ranks are a role's place in `MapRole.labelPriority` times this, plus
    /// the feature's own rank within its role, so a role's names keep
    /// together and its important ones come first.
    private static let rankStride = 1_000

    /// A line's names: the road's class, ten apart, then how far out from
    /// the middle the name is, so a road's middle is named before its ends
    /// and a bigger road before a smaller one.
    private static let lineRankStep = 10

    /// The rank a marker's title claims space at: before every name of the
    /// basemap's.
    private static let markerRank = -1

    private enum LineNames {
        /// Columns between one name along a line and the next: a long
        /// street is named again a screen's third further on, wide enough
        /// apart that the repeats read as one street's.
        static let interval = 40
        /// A name longer than the line it names would be read as naming
        /// something else: a lane, or a river at a zoom where the town is
        /// a few cells wide, goes unnamed until it is as long as its name.
        static let shortestNamedShare = 1.0
        /// The most names either way from a line's middle. A street in its
        /// tile has a few, hundreds on a camera far past the tile's zoom;
        /// one of more reaches far outside its tile, as a server's bytes
        /// may say, and is named once, where it is seen.
        static let mostEitherWay = 1_000.0
    }

    /// The middle of a cell, from its corner.
    private static let cellMiddle = 0.5

    /// What a request offered to the placer stands for.
    private enum Offered {
        /// The traveller's own cell, claimed with an empty name so no label
        /// is drawn over where they are.
        case traveller
        case marker
        case name(MapRole)
        case pointOfInterest(TileLabel, TileID)
    }

    /// Names, points of interest, markers and the traveller over the
    /// basemap. `background`, where given, is the ground every name and
    /// glyph is set on — the theme's own, over a satellite picture, as a
    /// hybrid map sets its names on a plate — so text reads over any photo.
    func drawLabels(_ items: [Item], content: [MapElement], camera: MapCamera, projection: Projection,
                    size: CanvasSize, context: GraphicsContext, theme: any Theme, background: Color?) {
        var requests: [LabelRequest] = []
        var offered: [Offered] = []
        let viewport = projection.viewport
        let cellWidth = Double(BrailleCell.dotColumns), cellHeight = Double(BrailleCell.dotRows)
        func onScreen(_ x: Double, _ y: Double) -> Bool {
            x >= 0 && x < viewport.width && y >= 0 && y < viewport.height
        }
        func cell(_ x: Double, _ y: Double) -> CanvasPoint { CanvasPoint(x: x / cellWidth, y: y / cellHeight) }
        var travellers: [(cell: CanvasPoint, glyph: String)] = []
        for case .traveller(let traveller) in content.map(\.kind) {
            // Through the frame's projection, not the camera's: over terrain
            // it stands on the ground, and a hill hides it.
            let northUp = camera.northUpPoint(for: traveller.coordinate, in: viewport)
            guard case let (x, y)? = projection.toScreen(x: northUp.x, y: northUp.y), onScreen(x, y) else {
                continue
            }
            let point = (x: x, y: y)
            let cell = CanvasPoint(x: (point.x / cellWidth).rounded(.down), y: (point.y / cellHeight).rounded(.down))
            travellers.append((cell, TravellerMarker.glyph(course: traveller.course, bearing: camera.bearing)))
            requests.append(LabelRequest(text: " ", anchor: CanvasPoint(x: cell.x + Self.cellMiddle,
                                                                        y: cell.y + Self.cellMiddle),
                                         rank: Self.markerRank - 1, style: .centred))
            offered.append(.traveller)
        }
        var markerCells: [CanvasPoint] = []
        for case .marker(let marker) in content.map(\.kind) {
            let northUp = camera.northUpPoint(for: marker.coordinate, in: viewport)
            guard case let (x, y)? = projection.toScreen(x: northUp.x, y: northUp.y), onScreen(x, y) else {
                continue
            }
            let point = (x: x, y: y)
            let anchor = cell(point.x, point.y)
            markerCells.append(anchor)
            requests.append(LabelRequest(text: marker.title, anchor: anchor, rank: Self.markerRank,
                                         style: .besideMarker))
            offered.append(.marker)
        }
        var cut = 0
        for item in items {
            guard case .vector(let vector) = item.tile.content else { continue }
            for label in vector.labels {
                // Named as the zoom the ground under it is drawn at would
                // name it: the middle's flat, less on a pitched camera's far
                // ground, which shows only what a map that far out shows.
                let northUpX = item.originX + label.x * item.side, northUpY = item.originY + label.y * item.side
                let zoom = projection.zoom(atX: northUpX, y: northUpY)
                guard label.role.isVisible(atZoom: zoom) else { continue }
                if label.pointOfInterest != nil,
                   label.importance > pointOfInterestDensity.maximumRank(atZoom: zoom, tileZoom: item.tile.id.zoom) {
                    cut += 1
                    continue
                }
                guard item.covers(x: northUpX, y: northUpY) else { continue }
                // Turned and tipped to where the camera puts the point; the
                // name stays level and its size, as text on a screen must.
                guard case let (x, y)? = projection.toScreen(x: northUpX, y: northUpY), onScreen(x, y) else {
                    continue
                }
                let rank = (label.role.labelRank ?? 0) * Self.rankStride
                    + min(max(label.importance, 0), Self.rankStride - 1)
                if label.pointOfInterest != nil {
                    requests.append(LabelRequest(text: label.text, anchor: cell(x, y), rank: rank,
                                                 style: .pointOfInterest))
                    offered.append(.pointOfInterest(label, item.tile.id))
                } else {
                    requests.append(LabelRequest(text: label.text, anchor: cell(x, y), rank: rank, style: .centred))
                    offered.append(.name(label.role))
                }
            }
            for line in vector.lineLabels where projection.footprint != nil || line.role.isVisible(atZoom: camera.zoom) {
                let anchors = lineAnchors(line, in: item, projection: projection)
                for (index, anchor) in anchors.enumerated()
                where line.role.isVisible(atZoom: projection.zoom(atX: anchor.northUpX, y: anchor.northUpY)) {
                    let rank = (line.role.labelRank ?? 0) * Self.rankStride
                        + min(max(line.importance, 0) * Self.lineRankStep + min(index, Self.lineRankStep - 1),
                              Self.rankStride - 1)
                    requests.append(LabelRequest(text: line.text, anchor: cell(anchor.x, anchor.y), rank: rank,
                                                 style: .centred))
                    offered.append(.name(line.role))
                }
            }
        }
        statistics.pointsOfInterestCut = cut
        statistics.labelsOffered = requests.count
        let placed = labelPlacer.place(requests, in: Size(width: Int(size.width), height: Int(size.height)))
        placedLabels = placed
        statistics.labelsPlaced = placed.count

        var pointsOfInterest: [MapPointOfInterest] = []
        for label in placed {
            guard case .pointOfInterest(let tileLabel, let tileID) = offered[label.request],
                  let kind = tileLabel.pointOfInterest else { continue }
            let anchor = requests[label.request].anchor
            let column = Int(anchor.x.rounded(.down)), row = Int(anchor.y.rounded(.down))
            context.draw(Text(TextSpan(kind.category.glyph, foreground: kind.category.colour(in: theme),
                                       background: background, bold: true)),
                         at: CanvasPoint(x: Double(column), y: Double(row)), anchor: .topLeading)
            let count = Double(TileID.tilesPerSide(atZoom: tileID.zoom))
            let coordinate = WebMercator.unproject(WorldPoint(x: (Double(tileID.x) + tileLabel.x) / count,
                                                              y: (Double(tileID.y) + tileLabel.y) / count))
            pointsOfInterest.append(MapPointOfInterest(
                name: tileLabel.text, category: kind.category, featureClass: kind.featureClass,
                subclass: kind.subclass, featureID: kind.featureID, coordinate: coordinate, column: column, row: row,
                nameColumns: label.showsText ? label.column..<(label.column + label.width) : nil,
                nameRow: label.showsText ? label.row : nil))
        }
        placedPointsOfInterest = pointsOfInterest
        statistics.pointsOfInterestPlaced = pointsOfInterest.count

        for cell in markerCells {
            context.draw(Text(TextSpan(Glyphs.marker, foreground: theme.accent, bold: true)),
                         at: CanvasPoint(x: cell.x.rounded(.down), y: cell.y.rounded(.down)), anchor: .topLeading)
        }
        for traveller in travellers {
            context.draw(Text(TextSpan(traveller.glyph, foreground: theme.foregroundEmphasis, background: theme.info,
                                       bold: true)),
                         at: traveller.cell, anchor: .topLeading)
        }
        for label in placed where label.showsText {
            if case .traveller = offered[label.request] { continue }
            let role: MapRole? = switch offered[label.request] {
            case .traveller, .marker: nil
            case .name(let role): role
            case .pointOfInterest: .poiLabel
            }
            let span = TextSpan(label.text,
                                foreground: role.map { $0.colour(in: theme) } ?? theme.foregroundEmphasis,
                                background: background, bold: role.map(\.isBoldLabel) ?? true)
            context.draw(Text(span), at: CanvasPoint(x: Double(label.column), y: Double(label.row)),
                         anchor: .topLeading)
        }
    }

    /// Where a line's name is offered this frame, in dots, in the order
    /// they claim space: every ``LineNames/interval`` columns along the
    /// line out from its middle, those on screen; and where none is, the
    /// middle of the longest stretch the screen shows, so a street that
    /// crosses the view is named however close the camera is, or however
    /// far the line reaches.
    private func lineAnchors(_ line: LineLabel, in item: Item,
                             projection: Projection) -> [(x: Double, y: Double, northUpX: Double, northUpY: Double)] {
        let side = item.side, originX = item.originX, originY = item.originY
        let viewport = projection.viewport, reach = projection.reach
        guard originX + line.maximumX * side >= reach.left, originX + line.minimumX * side <= reach.right,
              originY + line.maximumY * side >= reach.top, originY + line.minimumY * side <= reach.bottom else {
            return []
        }
        let cellWidth = Double(BrailleCell.dotColumns)
        let textDots = Double(labelPlacer.width(of: line.text)) * cellWidth
        let lengthDots = line.length * side
        guard textDots > 0, lengthDots >= textDots * LineNames.shortestNamedShare else { return [] }
        /// A point of the line north up, in dots, and where the camera
        /// puts it on screen, if it is in front of the eye.
        func screen(_ point: (x: Double, y: Double)) -> (northUpX: Double, northUpY: Double, x: Double, y: Double)? {
            let northUpX = originX + point.x * side, northUpY = originY + point.y * side
            return projection.toScreen(x: northUpX, y: northUpY).map { (northUpX, northUpY, $0.x, $0.y) }
        }
        func shows(_ point: (northUpX: Double, northUpY: Double, x: Double, y: Double)?) -> Bool {
            guard let point else { return false }
            return point.x >= 0 && point.x < viewport.width && point.y >= 0 && point.y < viewport.height
                && item.covers(x: point.northUpX, y: point.northUpY)
        }
        let interval = max(Double(LineNames.interval) * cellWidth, textDots + cellWidth) / side
        let middle = line.length / 2
        let steps = (middle / interval).rounded(.down)
        var anchors: [(x: Double, y: Double, northUpX: Double, northUpY: Double)] = []
        for step in 0..<(steps <= LineNames.mostEitherWay ? Int(steps) + 1 : 0) {
            for distance in step == 0 ? [middle] : [middle - Double(step) * interval, middle + Double(step) * interval] {
                if let point = screen(line.point(at: distance)), shows(point) {
                    anchors.append((point.x, point.y, point.northUpX, point.northUpY))
                }
            }
        }
        if anchors.isEmpty, let stretch = longestVisibleStretch(of: line, in: item, projection: projection) {
            if let point = screen(line.point(at: (stretch.lowerBound + stretch.upperBound) / 2)), shows(point) {
                anchors.append((point.x, point.y, point.northUpX, point.northUpY))
            }
        }
        return anchors
    }

    /// The longest run of the line inside the viewport, as distances along
    /// it in the unit square: each segment clipped to the viewport by
    /// Liang and Barsky's parametric test ("A new concept and method for
    /// line clipping", ACM TOG 3(1), 1984).
    private func longestVisibleStretch(of line: LineLabel, in item: Item,
                                       projection: Projection) -> ClosedRange<Double>? {
        let viewport = projection.viewport
        var best: ClosedRange<Double>?
        var current: ClosedRange<Double>?
        for index in 1..<line.xs.count {
            // Projected first: a turn keeps a point's share of the way along
            // a segment, so the clip's fractions are the line's. A pitch
            // bends them toward the near end, which moves the stretch's
            // middle a little along the line, still on it; a segment that
            // reaches behind the eye counts as off screen.
            guard case let (startX, startY)? = projection.toScreen(x: item.originX + line.xs[index - 1] * item.side,
                                                                   y: item.originY + line.ys[index - 1] * item.side),
                  case let (endX, endY)? = projection.toScreen(x: item.originX + line.xs[index] * item.side,
                                                               y: item.originY + line.ys[index] * item.side) else {
                current = nil
                continue
            }
            let deltaX = endX - startX, deltaY = endY - startY
            var entering = 0.0, leaving = 1.0
            let edges = [(-deltaX, startX), (deltaX, viewport.width - startX),
                         (-deltaY, startY), (deltaY, viewport.height - startY)]
            var inside = true
            for (direction, distance) in edges {
                if direction == 0 {
                    if distance < 0 { inside = false }
                    continue
                }
                let crossing = distance / direction
                if direction < 0 { entering = max(entering, crossing) } else { leaving = min(leaving, crossing) }
            }
            let segmentStart = line.distances[index - 1], segmentLength = line.distances[index] - segmentStart
            if inside, entering < leaving {
                let visible = (segmentStart + entering * segmentLength)...(segmentStart + leaving * segmentLength)
                if let run = current, run.upperBound >= visible.lowerBound {
                    current = run.lowerBound...visible.upperBound
                } else {
                    current = visible
                }
            } else {
                current = nil
            }
            if let run = current, run.upperBound - run.lowerBound > (best.map { $0.upperBound - $0.lowerBound } ?? 0) {
                best = run
            }
        }
        return best
    }
}
