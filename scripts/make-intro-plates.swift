// Derives the intro's three plates from its technology backdrop (apps/zgx/ui/assets/art/kense-tech.jpg).
// Prefer scripts/make-intro-tech.swift, which draws that backdrop and writes the plates.
// each a step brighter, so the intro's crossfade still reads as light coming up.
// Usage: swift scripts/make-intro-plates.swift

import AppKit
import CoreImage

let art = URL(fileURLWithPath: CommandLine.arguments[0])
    .deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("apps/zgx/ui/assets/art")
let source = CIImage(contentsOf: art.appendingPathComponent("kense-tech.jpg"))!
let context = CIContext()

func plate(_ out: String, exposure: Double, saturation: Double) {
    let controls = CIFilter(name: "CIColorControls")!
    controls.setValue(source, forKey: kCIInputImageKey)
    controls.setValue(saturation, forKey: kCIInputSaturationKey)
    let lit = CIFilter(name: "CIExposureAdjust")!
    lit.setValue(controls.outputImage!, forKey: kCIInputImageKey)
    lit.setValue(exposure, forKey: kCIInputEVKey)
    let image = context.createCGImage(lit.outputImage!, from: source.extent)!
    let data = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.9])!
    try! data.write(to: art.appendingPathComponent(out))
}

plate("kense-plate-1.jpg", exposure: -0.55, saturation: 1.45)
plate("kense-plate-2.jpg", exposure: -0.25, saturation: 1.2)
plate("kense-plate-3.jpg", exposure: 0, saturation: 1)
