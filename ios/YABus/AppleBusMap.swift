import Foundation

// UIKit and Flutter both use logical points, not physical pixels. A view
// rotation must not change the zoom reported to the city clustering logic.
enum BusMapProjection {
  static func unitsPerPoint(zoom: Double, world: Double) -> Double {
    world / (256 * pow(2, min(max(zoom, 1), 22)))
  }

  static func zoom(dx: Double, dy: Double, span: Double, world: Double) -> Double {
    let horizontal = min(abs(dx), abs(world - abs(dx)))
    return log2(world * span / (256 * max(0.001, hypot(horizontal, dy))))
  }

  static func pointerAngle(heading: Double, bearing: Double) -> Double {
    (heading - bearing) * .pi / 180
  }
}

#if canImport(UIKit)
import Flutter
import MapKit
import UIKit

final class AppleBusMapFactory: NSObject, FlutterPlatformViewFactory {
  private static let type = "tw.avianjay.taiwanbus.flutter/apple_bus_map"
  private let messenger: FlutterBinaryMessenger
  private let probe: FlutterMethodChannel

  static func register(in registry: FlutterPluginRegistry) {
    let plugin = "YABusAppleBusMap"
    guard !registry.hasPlugin(plugin), let registrar = registry.registrar(forPlugin: plugin) else {
      return
    }
    registrar.register(AppleBusMapFactory(messenger: registrar.messenger()), withId: type)
  }

  private init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
    probe = FlutterMethodChannel(name: Self.type, binaryMessenger: messenger)
    super.init()
    probe.setMethodCallHandler { call, result in
      if call.method == "available" {
        result(true)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func create(
    withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?
  ) -> FlutterPlatformView {
    AppleBusMap(frame: frame, channel: FlutterMethodChannel(
      name: "\(Self.type)/\(viewId)", binaryMessenger: messenger
    ))
  }
}

private typealias Row = [String: Any]

private final class BusPin: NSObject, MKAnnotation {
  let id: String
  @objc dynamic var coordinate: CLLocationCoordinate2D
  var title: String?
  var subtitle: String?
  var badge: UIImage?
  var pointer: UIImage?
  var heading = 0.0
  var opacity: CGFloat = 1
  var z: Float = 0
  var interactive = false

  init(id: String, coordinate: CLLocationCoordinate2D) {
    self.id = id
    self.coordinate = coordinate
  }

  func update(_ row: Row, images: [UIImage?]) {
    func image(_ index: Int) -> UIImage? {
      images.indices.contains(index) ? images[index] : nil
    }
    // A missing index means "unchanged"; -1 explicitly removes the image.
    if let index = row["image"] as? Int { badge = image(index) }
    if let index = row["pointer"] as? Int { pointer = image(index) }
    title = row["title"] as? String
    subtitle = row["subtitle"] as? String
    heading = row["heading"] as? Double ?? 0
    z = (row["z"] as? NSNumber)?.floatValue ?? 0
    opacity = CGFloat(row["alpha"] as? Double ?? 1)
    interactive = row["interactive"] as? Bool ?? false
  }
}

private final class BusPinView: MKAnnotationView {
  private let pointer = UIImageView()

  func render(_ pin: BusPin, bearing: Double) {
    annotation = pin
    image = pin.badge ?? UIImage(systemName: "circle.fill")?.withTintColor(
      .systemTeal, renderingMode: .alwaysOriginal
    )
    // A stop glyph is anchored at its bottom. Vehicle badges, heading arrows,
    // clusters and user dots share a single geographic centre.
    centerOffset = pin.id.hasPrefix("stop:") && pin.badge != nil
      ? CGPoint(x: 0, y: -bounds.height / 2) : .zero
    displayPriority = .required
    zPriority = MKAnnotationViewZPriority(rawValue: pin.z * 100)
    alpha = pin.opacity
    isEnabled = pin.interactive
    isAccessibilityElement = pin.interactive
    accessibilityTraits = .button
    accessibilityLabel = [pin.title, pin.subtitle].compactMap { $0 }.joined(separator: ", ")
    if pointer.superview == nil { addSubview(pointer) }
    pointer.image = pin.pointer
    pointer.bounds.size = pin.pointer?.size ?? .zero
    pointer.center = CGPoint(x: bounds.midX, y: bounds.midY)
    rotatePointer(bearing)
  }

  func rotatePointer(_ bearing: Double) {
    guard let pin = annotation as? BusPin, pin.pointer != nil else { return }
    pointer.transform = CGAffineTransform(rotationAngle: CGFloat(
      BusMapProjection.pointerAngle(heading: pin.heading, bearing: bearing)
    ))
  }
}

// Flutter may create platform views at zero size. Fit only once real bounds
// exist, and never reset a rider's position on ordinary layout passes.
private final class MapHost: UIView {
  var resized: (() -> Void)?
  private var previous = CGSize.zero

  override func layoutSubviews() {
    super.layoutSubviews()
    guard bounds.size != previous, !bounds.isEmpty else { return }
    previous = bounds.size
    resized?()
  }
}

private final class AppleBusMap: NSObject, FlutterPlatformView, MKMapViewDelegate,
  UIGestureRecognizerDelegate {
  private let host: MapHost
  private let map: MKMapView
  private let channel: FlutterMethodChannel
  private var pins = [String: BusPin]()
  private var lines = [MKPolyline: MKPolylineRenderer]()
  private var pending = [(String, Row)]()
  private var lastBearing = 0.0
  private var started = false

  init(frame: CGRect, channel: FlutterMethodChannel) {
    host = MapHost(frame: frame)
    map = MKMapView(frame: CGRect(origin: .zero, size: frame.size))
    self.channel = channel
    super.init()
    map.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    map.showsCompass = false
    map.pointOfInterestFilter = .excludingAll
    map.isPitchEnabled = false
    // Use only the app's existing opt-in location marker; MKMapView must
    // never request access on its own.
    map.showsUserLocation = false
    map.delegate = self
    host.addSubview(map)
    host.resized = { [weak self] in
      guard let self else { return }
      let commands = self.pending
      self.pending.removeAll()
      for (method, args) in commands { self.move(method, args) }
      self.reportCamera(idle: true)
    }
    let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
    let pan = UIPanGestureRecognizer(target: self, action: #selector(gesture(_:)))
    let pinch = UIPinchGestureRecognizer(target: self, action: #selector(gesture(_:)))
    let twist = UIRotationGestureRecognizer(target: self, action: #selector(gesture(_:)))
    for recognizer in [tap, pan, pinch, twist] as [UIGestureRecognizer] {
      recognizer.cancelsTouchesInView = false
      recognizer.delegate = self
      map.addGestureRecognizer(recognizer)
    }
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(nil); return }
      let args = call.arguments as? Row ?? [:]
      switch call.method {
      case "update": self.update(args)
      case "move", "fit", "north": self.move(call.method, args)
      default:
        result(FlutterMethodNotImplemented)
        return
      }
      result(nil)
    }
  }

  deinit {
    channel.setMethodCallHandler(nil)
    map.delegate = nil
  }

  func view() -> UIView { host }

  func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
    shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
  ) -> Bool { true }

  func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
    guard gestureRecognizer is UITapGestureRecognizer else { return true }
    var target = touch.view
    while let view = target, view !== map {
      if view is MKAnnotationView || view is UIControl { return false }
      target = view.superview
    }
    return true
  }

  @objc private func tapped() {
    channel.invokeMethod("tap", arguments: nil)
  }

  @objc private func gesture(_ sender: UIGestureRecognizer) {
    if sender.state == .began {
      channel.invokeMethod("gesture", arguments: nil)
    }
  }

  func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
    guard let pin = view.annotation as? BusPin, pin.interactive else { return }
    mapView.deselectAnnotation(pin, animated: false)
    channel.invokeMethod("marker", arguments: pin.id)
  }

  func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
    guard let pin = annotation as? BusPin else { return nil }
    let reuse = "busPin"
    let view = mapView.dequeueReusableAnnotationView(withIdentifier: reuse) as? BusPinView
      ?? BusPinView(annotation: pin, reuseIdentifier: reuse)
    view.render(pin, bearing: mapView.camera.heading)
    return view
  }

  func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
    if let line = overlay as? MKPolyline, let renderer = lines[line] { return renderer }
    return MKOverlayRenderer(overlay: overlay)
  }

  func mapViewDidFailLoadingMap(_ mapView: MKMapView, withError error: Error) {
    guard (error as NSError).code != NSURLErrorCancelled else { return }
    channel.invokeMethod("unavailable", arguments: nil)
  }

  private func update(_ args: Row) {
    map.overrideUserInterfaceStyle = args["dark"] as? Bool == true ? .dark : .light
    let images = (args["images"] as? [Row] ?? []).map { item -> UIImage? in
      guard let png = item["png"] as? FlutterStandardTypedData else { return nil }
      return UIImage(data: png.data, scale: CGFloat(item["scale"] as? Double ?? 1))
    }
    for id in args["remove"] as? [String] ?? [] {
      if let old = pins.removeValue(forKey: id) { map.removeAnnotation(old) }
    }
    var added = [BusPin]()
    for row in args["markers"] as? [Row] ?? [] {
      guard let id = row["id"] as? String, let coordinate = coordinate(row) else { continue }
      if let pin = pins[id] {
        pin.update(row, images: images)
        if pin.coordinate.latitude != coordinate.latitude ||
            pin.coordinate.longitude != coordinate.longitude {
          pin.coordinate = coordinate
        }
        (map.view(for: pin) as? BusPinView)?.render(pin, bearing: map.camera.heading)
      } else {
        let pin = BusPin(id: id, coordinate: coordinate)
        pin.update(row, images: images)
        pins[id] = pin
        added.append(pin)
      }
    }
    if !added.isEmpty { map.addAnnotations(added) }
    if let paths = args["lines"] as? [Row] {
      map.removeOverlays(Array(lines.keys))
      lines.removeAll()
      for path in paths { addLine(path) }
    }
  }

  private func addLine(_ row: Row) {
    guard let bytes = (row["points"] as? FlutterStandardTypedData)?.data,
      bytes.count >= 32, bytes.count.isMultiple(of: 16),
      let color = (row["color"] as? NSNumber)?.uint32Value else { return }
    let points = bytes.withUnsafeBytes { raw -> [CLLocationCoordinate2D] in
      stride(from: 0, to: raw.count, by: 16).map { i in
        CLLocationCoordinate2D(
          latitude: raw.loadUnaligned(fromByteOffset: i, as: Double.self),
          longitude: raw.loadUnaligned(fromByteOffset: i + 8, as: Double.self)
        )
      }
    }
    guard points.allSatisfy({ CLLocationCoordinate2DIsValid($0) }) else { return }
    let line = MKPolyline(coordinates: points, count: points.count)
    let renderer = MKPolylineRenderer(polyline: line)
    renderer.lineWidth = CGFloat(row["width"] as? Int ?? 5)
    renderer.lineJoin = .round
    renderer.lineCap = .round
    renderer.strokeColor = UIColor(
      red: CGFloat((color >> 16) & 255) / 255,
      green: CGFloat((color >> 8) & 255) / 255,
      blue: CGFloat(color & 255) / 255,
      alpha: CGFloat(color >> 24) / 255
    )
    lines[line] = renderer
    map.addOverlay(line, level: .aboveRoads)
  }

  private func coordinate(
    _ row: Row, latitude: String = "lat", longitude: String = "lon"
  ) -> CLLocationCoordinate2D? {
    guard let lat = row[latitude] as? Double, let lon = row[longitude] as? Double else { return nil }
    let point = CLLocationCoordinate2D(latitude: lat, longitude: lon)
    return CLLocationCoordinate2DIsValid(point) ? point : nil
  }

  private func move(_ method: String, _ row: Row) {
    let size = map.bounds.size
    guard size.width > 1, size.height > 1 else {
      pending.append((method, row))
      return
    }
    switch method {
    case "move":
      guard let center = coordinate(row) else { return }
      if let zoom = row["zoom"] as? Double {
        let unit = BusMapProjection.unitsPerPoint(zoom: zoom, world: MKMapRect.world.size.width)
        let origin = MKMapPoint(center)
        let width = unit * Double(size.width), height = unit * Double(size.height)
        map.setVisibleMapRect(MKMapRect(
          x: origin.x - width / 2, y: origin.y - height / 2, width: width, height: height
        ), animated: started)
      } else {
        // Following a vehicle changes only the centre, not heading or zoom.
        map.setCenter(center, animated: false)
      }
    case "fit":
      guard let sw = coordinate(row, latitude: "south", longitude: "west"),
        let ne = coordinate(row, latitude: "north", longitude: "east") else { return }
      let a = MKMapPoint(sw), b = MKMapPoint(ne)
      let rect = MKMapRect(
        x: min(a.x, b.x), y: min(a.y, b.y),
        width: max(1, abs(a.x - b.x)), height: max(1, abs(a.y - b.y))
      )
      let pad = min(CGFloat(row["padding"] as? Double ?? 28), min(size.width, size.height) / 3)
      let insets = UIEdgeInsets(top: pad, left: pad, bottom: pad, right: pad)
      map.setVisibleMapRect(rect, edgePadding: insets, animated: false)
    case "north":
      let camera = map.camera
      camera.heading = 0
      map.setCamera(camera, animated: true)
    default: return
    }
    started = true
    reportCamera(idle: true)
  }

  func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
    let bearing = mapView.camera.heading
    if lastBearing != bearing {
      lastBearing = bearing
      for pin in pins.values where pin.pointer != nil {
        (mapView.view(for: pin) as? BusPinView)?.rotatePointer(bearing)
      }
    }
    reportCamera(idle: false)
  }

  func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
    reportCamera(idle: true)
  }

  private func reportCamera(idle: Bool) {
    let bounds = map.bounds
    guard started, bounds.width > 1, bounds.height > 1 else { return }
    // Sampling along the screen, not the axis-aligned visibleMapRect, keeps
    // the city cluster threshold steady as the rider twists the map.
    let a = MKMapPoint(map.convert(
      CGPoint(x: bounds.width * 0.25, y: bounds.midY), toCoordinateFrom: map
    ))
    let b = MKMapPoint(map.convert(
      CGPoint(x: bounds.width * 0.75, y: bounds.midY), toCoordinateFrom: map
    ))
    let world = MKMapRect.world.size.width
    let zoom = BusMapProjection.zoom(
      dx: b.x - a.x, dy: b.y - a.y, span: Double(bounds.width) / 2, world: world
    )
    guard zoom.isFinite, CLLocationCoordinate2DIsValid(map.centerCoordinate) else { return }
    var camera = [
      "lat": map.centerCoordinate.latitude, "lon": map.centerCoordinate.longitude,
      "heading": map.camera.heading, "zoom": zoom,
    ]
    if idle {
      let rect = map.visibleMapRect
      let sw = MKMapPoint(x: rect.minX, y: rect.maxY).coordinate
      let ne = MKMapPoint(x: rect.maxX, y: rect.minY).coordinate
      if CLLocationCoordinate2DIsValid(sw), CLLocationCoordinate2DIsValid(ne) {
        camera["south"] = sw.latitude
        camera["north"] = ne.latitude
        camera["west"] = rect.size.width >= world ? -180 : sw.longitude
        camera["east"] = rect.size.width >= world ? 179.999999 : ne.longitude
      }
    }
    channel.invokeMethod("camera", arguments: camera)
  }
}
#endif
