import CalorieCore
import SwiftUI

/// The camera in its three modes. Its own `NavigationStack` leads to what a barcode or a label turns up.
struct CameraView: View { @State var mode: CameraMode; var body: some View { Text("Camera") } }
