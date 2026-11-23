import Foundation

// A program whose entry point is @main, in a file not named main.swift: it links only with -parse-as-library.
@main struct AppDelegate {
  static func main() {
    print("Hello from @main")
  }
}
