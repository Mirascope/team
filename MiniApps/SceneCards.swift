import SwiftUI

@main
struct SceneCardsApp: App {
    var body: some Scene { WindowGroup { SceneEditor() } }
}

private struct SceneEditor: View {
    @AppStorage("place") private var place = ""
    @AppStorage("cast") private var cast = ""
    @AppStorage("turn") private var turn = ""
    @AppStorage("dialogue") private var dialogue = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Setting") {
                    TextField("Where and when?", text: $place, axis: .vertical)
                    TextField("Who’s here?", text: $cast, axis: .vertical)
                }
                Section("Turning point") {
                    TextField("What changes in this scene?", text: $turn, axis: .vertical)
                }
                Section("Dialogue") {
                    TextField("Write a line…", text: $dialogue, axis: .vertical)
                        .lineLimit(6...16).font(.body.monospaced())
                }
                ShareLink("Share scene", item: [place, cast, turn, dialogue].joined(separator: "\n\n"))
                    .disabled([place, cast, turn, dialogue].allSatisfy(\.isEmpty))
            }
            .navigationTitle("Scene Cards")
        }
    }
}
