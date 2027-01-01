// Simulator-only visual check. Fixed, public locations, no app data or location access.
// A renderer callback alone doesn't tell us whether imagery is present.
import UIKit
import MapKit

@main
final class MapProbe: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        self.window = window
        let controller = UIViewController()
        window.rootViewController = controller
        let root = controller.view!
        root.backgroundColor = .systemBackground
        let column = UIStackView()
        column.translatesAutoresizingMaskIntoConstraints = false
        column.axis = .vertical
        column.spacing = 6
        column.distribution = .fillEqually
        root.addSubview(column)
        let safe = root.safeAreaLayoutGuide
        NSLayoutConstraint.activate([column.topAnchor.constraint(equalTo: safe.topAnchor),
            column.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            column.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            column.trailingAnchor.constraint(equalTo: safe.trailingAnchor)])
        var views = [(MKMapView, CLLocationCoordinate2D)]()
        for (city, lat, lon) in [("东京 · 上野公园", 35.7155, 139.7745),
                                  ("巴黎 · 埃菲尔铁塔", 48.85837, 2.29448)] {
            let frame = UIStackView()
            frame.axis = .vertical
            column.addArrangedSubview(frame)
            let title = UILabel()
            title.text = city
            title.textAlignment = .center
            title.font = .boldSystemFont(ofSize: 19)
            frame.addArrangedSubview(title)
            title.heightAnchor.constraint(equalToConstant: 32).isActive = true
            let row = UIStackView()
            row.spacing = 4
            row.distribution = .fillEqually
            frame.addArrangedSubview(row)
            for hybrid in [true, false] {
                let cell = UIStackView()
                cell.axis = .vertical
                row.addArrangedSubview(cell)
                let label = UILabel()
                label.text = hybrid ? "混合" : "卫星影像"
                label.textAlignment = .center
                label.heightAnchor.constraint(equalToConstant: 28).isActive = true
                cell.addArrangedSubview(label)
                let map = MKMapView()
                map.showsUserLocation = false
                map.isPitchEnabled = false
                map.isRotateEnabled = false
                if hybrid {
                    let config = MKHybridMapConfiguration(elevationStyle: .flat)
                    config.pointOfInterestFilter = .excludingAll
                    map.preferredConfiguration = config
                } else { map.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .flat) }
                cell.addArrangedSubview(map)
                views.append((map, .init(latitude: lat, longitude: lon)))
            }
        }
        window.makeKeyAndVisible()
        root.layoutIfNeeded()
        for (map, center) in views {
            map.setRegion(.init(center: center, latitudinalMeters: 1000, longitudinalMeters: 1000), animated: false)
        }
        return true
    }
}
