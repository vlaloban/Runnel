import Cocoa

let img = NSImage(size: NSSize(width: 1024, height: 1024))
img.lockFocus()
let path = NSBezierPath(
  roundedRect: NSRect(x: 75, y: 75, width: 874, height: 874), xRadius: 205, yRadius: 205)
NSGradient(
  starting: NSColor(red: 0.11, green: 0.36, blue: 0.63, alpha: 1),
  ending: NSColor(red: 0.025, green: 0.095, blue: 0.2, alpha: 1))!.draw(in: path, angle: -75)
let sym = NSImage(systemSymbolName: "lock.shield.fill", accessibilityDescription: nil)!
  .withSymbolConfiguration(.init(paletteColors: [.white, .systemMint]))!
sym.draw(in: NSRect(x: 262, y: 228, width: 500, height: 568))
img.unlockFocus()
try NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using: .png, properties: [:])!
  .write(to: URL(fileURLWithPath: "icon.png"))
