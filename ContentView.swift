import CoreLocation
import SwiftUI

struct Pharmacy: Identifiable {
    let id: Int
    let name: String
    let coordinate: CLLocationCoordinate2D
    var distance: CLLocationDistance?
}

@MainActor
final class PharmacyModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var pharmacies: [Pharmacy] = []
    @Published var status = "Use your location to find pharmacies."
    @Published var isSearching = false

    private let locationManager = CLLocationManager()
    private var currentLocation: CLLocation?

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func requestLocation() {
        locationManager.requestWhenInUseAuthorization()
        locationManager.startUpdatingLocation()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        manager.stopUpdatingLocation()
        currentLocation = location
        Task { await search(origin: location) }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        status = "Could not get location: \(error.localizedDescription)"
    }

    func search(origin: CLLocation) async {
        isSearching = true
        status = "Finding nearby pharmacies..."
        defer { isSearching = false }

        let radius = 5000
        let lat = origin.coordinate.latitude
        let lon = origin.coordinate.longitude
        let query = """
        [out:json][timeout:25];
        (node["amenity"="pharmacy"](around:\(radius),\(lat),\(lon));
         way["amenity"="pharmacy"](around:\(radius),\(lat),\(lon));
         relation["amenity"="pharmacy"](around:\(radius),\(lat),\(lon)););
        out center;
        """

        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://overpass-api.de/api/interpreter?data=\(encoded)") else {
            status = "Could not build search request."
            return
        }

        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let response = try JSONDecoder().decode(OverpassResponse.self, from: data)
            let found = response.elements.compactMap { element -> Pharmacy? in
                guard let lat = element.lat ?? element.center?.lat,
                      let lon = element.lon ?? element.center?.lon else { return nil }
                let coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lon)
                let distance = origin.distance(from: CLLocation(latitude: lat, longitude: lon))
                return Pharmacy(
                    id: element.id,
                    name: element.tags?.name ?? "Unnamed pharmacy",
                    coordinate: coordinate,
                    distance: distance
                )
            }.sorted { ($0.distance ?? .greatestFiniteMagnitude) < ($1.distance ?? .greatestFiniteMagnitude) }

            pharmacies = found
            status = found.isEmpty ? "No pharmacies found within 5 km." : "\(found.count) pharmacies found."
        } catch {
            status = "Could not load pharmacies: \(error.localizedDescription)"
        }
    }
}

struct ContentView: View {
    @StateObject private var model = PharmacyModel()

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Button {
                    model.requestLocation()
                } label: {
                    if model.isSearching {
                        ProgressView().tint(.white)
                    } else {
                        Text("Use my location")
                    }
                }
                .frame(maxWidth: .infinity)
                .buttonStyle(.borderedProminent)
                .tint(.green)

                Text(model.status)
                    .foregroundStyle(.secondary)

                List(model.pharmacies) { pharmacy in
                    VStack(alignment: .leading) {
                        Text(pharmacy.name).font(.headline)
                        if let distance = pharmacy.distance {
                            Text(distance < 1000
                                 ? "\(Int(distance)) m"
                                 : String(format: "%.1f km", distance / 1000))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .listStyle(.plain)
            }
            .padding()
            .navigationTitle("Nearest pharmacy")
        }
    }
}

private struct OverpassResponse: Decodable {
    let elements: [OverpassElement]
}

private struct OverpassElement: Decodable {
    let id: Int
    let lat: Double?
    let lon: Double?
    let center: OverpassCenter?
    let tags: OverpassTags?
}

private struct OverpassCenter: Decodable {
    let lat: Double
    let lon: Double
}

private struct OverpassTags: Decodable {
    let name: String?
}
