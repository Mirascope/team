import Foundation

@main enum ReflexCLI {
  static func main() throws {
    var screen = Screen()
    struct Snapshot: Encodable {
      var state: Screen
      var actions: [String]
      var session: String?
    }
    while let line = readLine() {
      if !line.isEmpty { screen.send(try JSONDecoder().decode(Action.self, from: Data(line.utf8))) }
      let data = try JSONEncoder().encode(
        Snapshot(state: screen, actions: screen.actions, session: screen.session))
      print(String(decoding: data, as: UTF8.self))
    }
  }
}
