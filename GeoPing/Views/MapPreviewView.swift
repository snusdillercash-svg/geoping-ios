import MapKit
import SwiftUI

struct MapPreviewView: UIViewRepresentable {
    let location: CLLocation?

    func makeUIView(context: Context) -> MKMapView {
        let mapView = MKMapView()
        mapView.showsUserLocation = true
        mapView.isRotateEnabled = false
        return mapView
    }

    func updateUIView(_ uiView: MKMapView, context: Context) {
        guard let location = location else { return }
        let region = MKCoordinateRegion(
            center: location.coordinate,
            latitudinalMeters: 600,
            longitudinalMeters: 600
        )
        uiView.setRegion(region, animated: true)

        uiView.removeAnnotations(uiView.annotations)
        let pin = MKPointAnnotation()
        pin.coordinate = location.coordinate
        pin.title = "Текущая точка"
        uiView.addAnnotation(pin)
    }
}
