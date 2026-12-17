import SwiftUI

#if !canImport(SwiftUI, _version: 8.2)
  #error("Mirascope requires the SwiftUI action rail API in the iOS 27.3 SDK.")
#endif

@available(iOS 27.1, *)
struct RailProbe: View {
  @State private var taps = 0
  var body: some View {
    Text("Duo").toolbar {
      ToolbarItem(placement: .topBarTrailing) { Button("Profile") { taps += 1 } }
        .axisBehavior(.verticalPreferred)
    }
  }
}
