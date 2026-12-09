import AppKit
import AVFoundation

// Writes the current desktop wallpaper as a PNG, for the screenshot backdrop:
// a still frame for an aerial (video) wallpaper, the image itself otherwise.
// Exits 1 when no wallpaper can be resolved; screenshots.sh then falls back
// to the gradient.
//
//   swift Screenshots/wallpaper.swift <out.png>

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let store = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/com.apple.wallpaper")

func fail(_ why: String) -> Never {
    FileHandle.standardError.write(Data("wallpaper: \(why)\n".utf8)); exit(1)
}
func plist(_ data: Data) -> [String: Any]? {
    try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
}
func write(_ image: CGImage) {
    let rep = NSBitmapImageRep(cgImage: image)
    try! rep.representation(using: .png, properties: [:])!.write(to: out)
    print("wallpaper \(out.path) \(image.width)x\(image.height)")
    exit(0)
}

guard let index = (try? Data(contentsOf: store.appendingPathComponent("Store/Index.plist"))).flatMap(plist),
      let all = index["AllSpacesAndDisplays"] as? [String: Any],
      let linked = (all["Linked"] ?? all["Desktop"]) as? [String: Any],
      let content = linked["Content"] as? [String: Any],
      let choice = (content["Choices"] as? [[String: Any]])?.first else { fail("no wallpaper store") }

// a picture: its file URL is listed in the choice
if let file = (choice["Files"] as? [[String: Any]])?.first?["relative"] as? String,
   let url = URL(string: file), let image = NSImage(contentsOf: url),
   let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
    write(cg)
}

// an aerial: the configuration names the downloaded video
if (choice["Provider"] as? String)?.contains("aerials") == true,
   let config = (choice["Configuration"] as? Data).flatMap(plist),
   let id = config["assetID"] as? String {
    let video = store.appendingPathComponent("aerials/videos/\(id).mov")
    guard FileManager.default.fileExists(atPath: video.path) else { fail("aerial \(id) not downloaded") }
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: video))
    generator.appliesPreferredTrackTransform = true
    // a few seconds in, past any fade from black
    guard let frame = try? generator.copyCGImage(at: CMTime(seconds: 8, preferredTimescale: 600),
                                                 actualTime: nil) else { fail("cannot read \(video.path)") }
    write(frame)
}
fail("unsupported wallpaper provider \(choice["Provider"] ?? "?")")
