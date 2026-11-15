import Foundation
import CoreGraphics
import PDFKit
import ImageIO

/// An independent raster object, never a screenshot of the PDF page.
nonisolated struct PDFWordImage: Sendable {
    let data: Data
    /// Cropped/rotated output-page coordinates, measured from the top left in points.
    let bounds: CGRect
}

nonisolated struct PDFWordImageExtraction: Sendable {
    let images: [PDFWordImage]
    let warnings: [String]
}

nonisolated enum PDFWordImages {
    static func extract(_ page: PDFPage) throws -> PDFWordImageExtraction {
        try Task.checkCancellation()
        guard let reference = page.pageRef else {
            return PDFWordImageExtraction(images: [], warnings: ["Page image content could not be read."])
        }
        let crop = reference.getBoxRect(.cropBox)
        let rotation = ((reference.rotationAngle % 360) + 360) % 360
        guard crop.width > 0, crop.height > 0, crop.width <= 2_880, crop.height <= 2_880,
              [0, 90, 180, 270].contains(rotation) else {
            return PDFWordImageExtraction(images: [], warnings: ["Unsupported page geometry; embedded images were omitted."])
        }
        let size = rotation == 90 || rotation == 270
            ? CGSize(width: crop.height, height: crop.width) : crop.size
        let output = CGRect(origin: .zero, size: size)
        let transform = reference.getDrawingTransform(.cropBox, rect: output, rotate: 0, preserveAspectRatio: true)
        let extraction = ImageScanner(pageTransform: transform, output: output)
        let stream = CGPDFContentStreamCreateWithPage(reference)
        defer { CGPDFContentStreamRelease(stream) }
        extraction.scan(stream, state: .init(transform: .identity, clip: output), ancestors: [], resources: ImageScanner.resources(reference.dictionary))
        try Task.checkCancellation()
        return PDFWordImageExtraction(images: extraction.images, warnings: extraction.warnings)
    }

    /// Scanner callbacks are synchronous. No PDFKit/CoreGraphics reference leaves this invocation.
    private nonisolated final class ImageScanner {
        struct State {
            var transform: CGAffineTransform
            var clip: CGRect
            var unsupportedGraphics = false
        }
        final class Frame {
            let owner: ImageScanner
            var state: State
            var stack: [State] = []
            // The current path is NOT saved/restored by q/Q. Only a single re is proven safe.
            var pathRectangle: CGRect?
            var pathHasSegments = false
            var pendingClip = false

            func finishPath() {
                if pendingClip {
                    // Deliberately admit only a rectangle covering the entire active clip.
                    // Smaller, compound, curved or skewed paths remain explicit omissions.
                    if let rect = pathRectangle, rect.contains(state.clip) {
                        state.clip = state.clip.intersection(rect)
                    } else {
                        state.unsupportedGraphics = true
                        owner.warn("Images using unsupported path clipping were omitted.")
                    }
                }
                pathRectangle = nil
                pathHasSegments = false
                pendingClip = false
            }
            let ancestors: [CGPDFStreamRef]
            let resources: CGPDFDictionaryRef?
            init(owner: ImageScanner, state: State, ancestors: [CGPDFStreamRef], resources: CGPDFDictionaryRef?) {
                self.owner = owner
                self.state = state
                self.ancestors = ancestors
                self.resources = resources
            }
        }

        let pageTransform: CGAffineTransform
        let output: CGRect
        var images: [PDFWordImage] = []
        var warnings: [String] = []
        var byteCount = 0
        var operators = 0
        var stopped = false
        static let pixelLimit = 16_000_000
        static let byteLimit = 20 * 1_024 * 1_024
        static let operatorLimit = 100_000

        init(pageTransform: CGAffineTransform, output: CGRect) {
            self.pageTransform = pageTransform
            self.output = output
        }

        func warn(_ message: String) {
            // Bounded, deduplicated notes; image names from untrusted input are not retained.
            if warnings.count < 32, !warnings.contains(message) { warnings.append(message) }
        }

        func tick(_ scanner: CGPDFScannerRef) -> Bool {
            operators += 1
            if Task.isCancelled || stopped || operators > Self.operatorLimit {
                if operators > Self.operatorLimit { warn("Page image operator limit reached; remaining images were omitted.") }
                stopped = true
                CGPDFScannerStop(scanner)
                return false
            }
            return true
        }

        static func frame(_ info: UnsafeMutableRawPointer?) -> Frame {
            Unmanaged<Frame>.fromOpaque(info!).takeUnretainedValue()
        }

        static func resources(_ page: CGPDFDictionaryRef?) -> CGPDFDictionaryRef? {
            var current = page
            for _ in 0..<16 {
                guard let dict = current else { return nil }
                var resources: CGPDFDictionaryRef?
                if CGPDFDictionaryGetDictionary(dict, "Resources", &resources) { return resources }
                var parent: CGPDFDictionaryRef?
                CGPDFDictionaryGetDictionary(dict, "Parent", &parent)
                current = parent
            }
            return nil
        }

        func scan(_ content: CGPDFContentStreamRef, state: State, ancestors: [CGPDFStreamRef], resources: CGPDFDictionaryRef?) {
            guard !stopped else { return }
            let frame = Frame(owner: self, state: state, ancestors: ancestors, resources: resources)
            guard let table = CGPDFOperatorTableCreate() else { return }
            defer { CGPDFOperatorTableRelease(table) }
            // Count every standard PDF operator, not just operators relevant to images.
            let other = "b b* B B* BDC BMC BT BX c CS cs d d0 d1 DP EMC ET EX f f* F G g h i j J K k l m M MP n re RG rg ri s S SC sc SCN scn sh T* Tc Td TD Tf Tj TJ TL Tm Tr Ts Tw Tz v w y \" ' EI"
            for name in other.split(separator: " ") {
                String(name).withCString { name in
                    CGPDFOperatorTableSetCallback(table, name) { scanner, info in
                        _ = ImageScanner.frame(info).owner.tick(scanner)
                    }
                }
            }
            CGPDFOperatorTableSetCallback(table, "q") { scanner, info in
                let f = ImageScanner.frame(info)
                guard f.owner.tick(scanner) else { return }
                guard f.stack.count < 64 else {
                    f.owner.warn("Image graphics-state stack limit reached; remaining images were omitted.")
                    f.owner.stopped = true
                    CGPDFScannerStop(scanner)
                    return
                }
                f.stack.append(f.state)
            }
            CGPDFOperatorTableSetCallback(table, "Q") { scanner, info in
                let f = ImageScanner.frame(info)
                guard f.owner.tick(scanner) else { return }
                if let saved = f.stack.popLast() { f.state = saved }
                else {
                    f.state.unsupportedGraphics = true
                    f.owner.warn("Unbalanced PDF graphics state; affected images were omitted.")
                }
            }
            CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
                let f = ImageScanner.frame(info)
                guard f.owner.tick(scanner) else { return }
                var values = [CGFloat](repeating: 0, count: 6)
                for index in (0..<6).reversed() {
                    guard CGPDFScannerPopNumber(scanner, &values[index]), values[index].isFinite else {
                        f.state.unsupportedGraphics = true
                        f.owner.warn("Invalid image transform; affected images were omitted.")
                        return
                    }
                }
                let t = CGAffineTransform(a: values[0], b: values[1], c: values[2], d: values[3], tx: values[4], ty: values[5])
                f.state.transform = t.concatenating(f.state.transform)
            }
            CGPDFOperatorTableSetCallback(table, "Do") { scanner, info in
                let f = ImageScanner.frame(info)
                guard f.owner.tick(scanner) else { return }
                var name: UnsafePointer<CChar>?
                guard CGPDFScannerPopName(scanner, &name), let name,
                      let object = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(scanner), "XObject", name) else {
                    f.owner.warn("Missing PDF image/Form resource; content was omitted.")
                    return
                }
                var stream: CGPDFStreamRef?
                guard CGPDFObjectGetValue(object, .stream, &stream), let stream else { return }
                f.owner.object(stream, scanner: scanner, frame: f)
            }
            CGPDFOperatorTableSetCallback(table, "re") { scanner, info in
                let f = ImageScanner.frame(info)
                guard f.owner.tick(scanner) else { return }
                var v = [CGFloat](repeating: 0, count: 4)
                let t = f.state.transform.concatenating(f.owner.pageTransform)
                var valid = !f.pathHasSegments && ImageScanner.isRectilinear(t)
                for i in (0..<4).reversed() {
                    if !CGPDFScannerPopNumber(scanner, &v[i]) || !v[i].isFinite || abs(v[i]) > 10_000_000 { valid = false }
                }
                f.pathRectangle = valid && v[2] != 0 && v[3] != 0
                    ? CGRect(x: v[0], y: v[1], width: v[2], height: v[3]).standardized.applying(t) : nil
                f.pathHasSegments = true
            }
            for operation in ["m", "l", "c", "v", "y"] {
                operation.withCString { name in
                    CGPDFOperatorTableSetCallback(table, name) { scanner, info in
                        let f = ImageScanner.frame(info)
                        guard f.owner.tick(scanner) else { return }
                        f.pathRectangle = nil
                        f.pathHasSegments = true
                    }
                }
            }
            for operation in ["n", "S", "s", "f", "F", "f*", "B", "B*", "b", "b*"] {
                operation.withCString { name in
                    CGPDFOperatorTableSetCallback(table, name) { scanner, info in
                        let f = ImageScanner.frame(info)
                        guard f.owner.tick(scanner) else { return }
                        f.finishPath()
                    }
                }
            }
            for operation in ["W", "W*"] {
                operation.withCString { name in
                    CGPDFOperatorTableSetCallback(table, name) { scanner, info in
                        let f = ImageScanner.frame(info)
                        guard f.owner.tick(scanner) else { return }
                        f.pendingClip = true
                    }
                }
            }
            CGPDFOperatorTableSetCallback(table, "gs") { scanner, info in
                let f = ImageScanner.frame(info)
                guard f.owner.tick(scanner) else { return }
                var name: UnsafePointer<CChar>?
                var dictionary: CGPDFDictionaryRef?
                guard CGPDFScannerPopName(scanner, &name), let name,
                      let resource = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(scanner), "ExtGState", name),
                      CGPDFObjectGetValue(resource, .dictionary, &dictionary), let dictionary,
                      ImageScanner.safeGraphicsState(dictionary) else {
                    f.state.unsupportedGraphics = true
                    f.owner.warn("Images using unsupported extended graphics states were omitted.")
                    return
                }
                // A safe dictionary does not clear an earlier unsupported state (q/Q can).
            }
            CGPDFOperatorTableSetCallback(table, "Tr") { scanner, info in
                let f = ImageScanner.frame(info)
                guard f.owner.tick(scanner) else { return }
                var mode = 0
                if !CGPDFScannerPopInteger(scanner, &mode) || !(0...3).contains(mode) {
                    f.state.unsupportedGraphics = true
                    f.owner.warn("Images using text clipping were omitted.")
                }
            }
            CGPDFOperatorTableSetCallback(table, "BI") { scanner, info in
                let f = ImageScanner.frame(info)
                guard f.owner.tick(scanner) else { return }
                f.owner.warn("Inline PDF images are not supported and were omitted.")
            }
            let scanner = CGPDFScannerCreate(content, table, Unmanaged.passUnretained(frame).toOpaque())
            defer { CGPDFScannerRelease(scanner) }
            if !CGPDFScannerScan(scanner), !stopped { warn("Malformed PDF content; some images may be missing.") }
            withExtendedLifetime(frame) {}
        }

        func object(_ stream: CGPDFStreamRef, scanner: CGPDFScannerRef, frame: Frame) {
            guard let dict = CGPDFStreamGetDictionary(stream) else { warn("Missing image/Form dictionary."); return }
            var subtype: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(dict, "Subtype", &subtype), let subtype else { return }
            switch String(cString: subtype) {
            case "Form":
                guard frame.ancestors.count < 12, !frame.ancestors.contains(stream) else {
                    warn("Cyclic or deeply nested PDF Form; nested images were omitted.")
                    return
                }
                var state = frame.state
                var matrix: CGPDFArrayRef?
                if CGPDFDictionaryGetArray(dict, "Matrix", &matrix), let matrix {
                    guard let t = Self.matrix(matrix) else { warn("Invalid Form matrix; nested images were omitted."); return }
                    state.transform = t.concatenating(state.transform)
                }
                let t = state.transform.concatenating(pageTransform)
                guard Self.isRectilinear(t) else { warn("Skewed or non-right-angle image transform; images were omitted."); return }
                var bbox: CGPDFArrayRef?
                guard CGPDFDictionaryGetArray(dict, "BBox", &bbox), let bbox, let rect = Self.rect(bbox) else {
                    warn("Invalid Form bounds; nested images were omitted."); return
                }
                state.clip = state.clip.intersection(rect.applying(t))
                if Self.has(dict, "Group") {
                    state.unsupportedGraphics = true
                    warn("Transparency-group Form images were omitted.")
                }
                var resources: CGPDFDictionaryRef?
                CGPDFDictionaryGetDictionary(dict, "Resources", &resources)
                guard let resources = resources ?? frame.resources else {
                    warn("Missing Form resources; nested images were omitted."); return
                }
                let nested = CGPDFContentStreamCreateWithStream(stream, resources, CGPDFScannerGetContentStream(scanner))
                defer { CGPDFContentStreamRelease(nested) }
                scan(nested, state: state, ancestors: frame.ancestors + [stream], resources: resources)
            case "Image":
                guard images.count < 200 else {
                    warn("Page image count limit (200) reached; remaining images were omitted.")
                    stopped = true
                    return
                }
                guard !frame.state.unsupportedGraphics else {
                    warn("Images with unsupported clipping, transparency or graphics state were omitted."); return
                }
                let t = frame.state.transform.concatenating(pageTransform)
                guard Self.isRectilinear(t) else {
                    warn("Skewed or non-right-angle image transform; images were omitted."); return
                }
                let bounds = CGRect(x: 0, y: 0, width: 1, height: 1).applying(t).intersection(frame.state.clip)
                guard !bounds.isNull, bounds.width > 0, bounds.height > 0 else { return }
                guard let image = decode(stream), !Task.isCancelled else { return }
                guard let png = png(image, transform: t, bounds: bounds), !Task.isCancelled else { return }
                guard png.count <= Self.byteLimit - byteCount else {
                    warn("Page image byte limit (20 MB) reached; remaining images were omitted.")
                    stopped = true
                    return
                }
                byteCount += png.count
                images.append(PDFWordImage(data: png, bounds: CGRect(x: bounds.minX, y: output.height - bounds.maxY, width: bounds.width, height: bounds.height)))
            default: break
            }
        }

        /// Whitelist rather than ignoring arbitrary gs: alpha/blend/soft-mask must be neutral.
        static func safeGraphicsState(_ dictionary: CGPDFDictionaryRef) -> Bool {
            final class Validation { var valid = true }
            let validation = Validation()
            CGPDFDictionaryApplyFunction(dictionary, { key, object, info in
                let check = Unmanaged<Validation>.fromOpaque(info!).takeUnretainedValue()
                let key = String(cString: key)
                switch key {
                case "Type", "BM", "SMask":
                    var name: UnsafePointer<CChar>?
                    guard CGPDFObjectGetValue(object, .name, &name), let name else { check.valid = false; return }
                    let value = String(cString: name)
                    if key == "Type" { check.valid = check.valid && value == "ExtGState" }
                    if key == "BM" { check.valid = check.valid && (value == "Normal" || value == "Compatible") }
                    if key == "SMask" { check.valid = check.valid && value == "None" }
                case "CA", "ca":
                    var value: CGFloat = 0
                    if CGPDFObjectGetType(object) == .integer {
                        var integer = 0
                        check.valid = check.valid && CGPDFObjectGetValue(object, .integer, &integer) && integer == 1
                    } else {
                        check.valid = check.valid && CGPDFObjectGetValue(object, .real, &value) && value == 1
                    }
                case "AIS", "OP", "op":
                    var value = true
                    check.valid = check.valid && CGPDFObjectGetValue(object, .boolean, &value) && !value
                default:
                    // Transfer functions, halftones, blend arrays and unknown extensions are not proven safe.
                    check.valid = false
                }
            }, Unmanaged.passUnretained(validation).toOpaque())
            return validation.valid
        }

        static func isRectilinear(_ t: CGAffineTransform) -> Bool {
            let values = [t.a, t.b, t.c, t.d, t.tx, t.ty]
            guard values.allSatisfy({ $0.isFinite && abs($0) <= 10_000_000 }) else { return false }
            let epsilon: CGFloat = 0.000001
            return (abs(t.b) < epsilon && abs(t.c) < epsilon && abs(t.a) > epsilon && abs(t.d) > epsilon)
                || (abs(t.a) < epsilon && abs(t.d) < epsilon && abs(t.b) > epsilon && abs(t.c) > epsilon)
        }

        static func matrix(_ array: CGPDFArrayRef) -> CGAffineTransform? {
            guard CGPDFArrayGetCount(array) == 6 else { return nil }
            var v = [CGFloat](repeating: 0, count: 6)
            for i in 0..<6 { guard CGPDFArrayGetNumber(array, i, &v[i]), v[i].isFinite else { return nil } }
            return CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
        }
        static func rect(_ array: CGPDFArrayRef) -> CGRect? {
            guard CGPDFArrayGetCount(array) == 4 else { return nil }
            var v = [CGFloat](repeating: 0, count: 4)
            for i in 0..<4 { guard CGPDFArrayGetNumber(array, i, &v[i]), v[i].isFinite else { return nil } }
            guard v[2] > v[0], v[3] > v[1] else { return nil }
            return CGRect(x: v[0], y: v[1], width: v[2] - v[0], height: v[3] - v[1])
        }
        static func has(_ dictionary: CGPDFDictionaryRef, _ key: String) -> Bool {
            var object: CGPDFObjectRef?
            return CGPDFDictionaryGetObject(dictionary, key, &object) && object.map { CGPDFObjectGetType($0) != .null } == true
        }

        func colorSpace(_ dictionary: CGPDFDictionaryRef) -> CGColorSpace? {
            var name: UnsafePointer<CChar>?
            if CGPDFDictionaryGetName(dictionary, "ColorSpace", &name), let name {
                switch String(cString: name) {
                case "DeviceRGB": return CGColorSpaceCreateDeviceRGB()
                case "DeviceGray": return CGColorSpaceCreateDeviceGray()
                default: return nil
                }
            }
            // CoreGraphics/UIKit emits an indirect [/ICCBased profile] for even opaque sRGB images.
            var array: CGPDFArrayRef?
            var stream: CGPDFStreamRef?
            guard CGPDFDictionaryGetArray(dictionary, "ColorSpace", &array), let array,
                  CGPDFArrayGetCount(array) == 2,
                  CGPDFArrayGetName(array, 0, &name), let name, String(cString: name) == "ICCBased",
                  CGPDFArrayGetStream(array, 1, &stream), let stream,
                  let profile = CGPDFStreamGetDictionary(stream) else { return nil }
            var count = 0, length = 0
            guard CGPDFDictionaryGetInteger(profile, "N", &count), count == 1 || count == 3,
                  CGPDFDictionaryGetInteger(profile, "Length", &length), length > 0, length <= 1_048_576,
                  !Self.has(profile, "Range") else { return nil }
            var format = CGPDFDataFormat.raw
            guard let data = CGPDFStreamCopyData(stream, &format), format == .raw,
                  CFDataGetLength(data) <= 1_048_576,
                  let space = CGColorSpace(iccData: data), space.numberOfComponents == count,
                  space.model == (count == 3 ? .rgb : .monochrome) else { return nil }
            return space
        }

        func decode(_ stream: CGPDFStreamRef) -> CGImage? {
            guard let dict = CGPDFStreamGetDictionary(stream) else { warn("Missing image dictionary."); return nil }
            var width = 0, height = 0, bits = 0, length = 0
            guard CGPDFDictionaryGetInteger(dict, "Width", &width), CGPDFDictionaryGetInteger(dict, "Height", &height),
                  width > 0, height > 0, width <= Self.pixelLimit, height <= Self.pixelLimit / width else {
                warn("Oversized or invalid raster image dimensions; image was omitted."); return nil
            }
            if CGPDFDictionaryGetInteger(dict, "Length", &length), length > Self.byteLimit {
                warn("Oversized encoded raster image; image was omitted."); return nil
            }
            var mask = false
            CGPDFDictionaryGetBoolean(dict, "ImageMask", &mask)
            var embeddedMask = 0
            CGPDFDictionaryGetInteger(dict, "SMaskInData", &embeddedMask)
            guard !mask, !Self.has(dict, "Mask"), !Self.has(dict, "SMask"), embeddedMask == 0 else {
                warn("Masked raster images are unsupported and were omitted."); return nil
            }

            guard let space = colorSpace(dict) else {
                warn("Unsupported raster color space or ICC profile; image was omitted."); return nil
            }
            let components = space.numberOfComponents
            if Self.has(dict, "Decode") {
                var decode: CGPDFArrayRef?
                guard CGPDFDictionaryGetArray(dict, "Decode", &decode), let decode,
                      CGPDFArrayGetCount(decode) == components * 2 else {
                    warn("Custom image Decode arrays are unsupported and were omitted."); return nil
                }
                for index in 0..<(components * 2) {
                    var value: CGFloat = 0
                    guard CGPDFArrayGetNumber(decode, index, &value), value == CGFloat(index % 2) else {
                        warn("Custom image Decode arrays are unsupported and were omitted."); return nil
                    }
                }
            }
            CGPDFDictionaryGetInteger(dict, "BitsPerComponent", &bits)
            guard bits == 8 else { warn("Only 8-bit RGB/gray raster images are supported; image was omitted."); return nil }
            guard !Task.isCancelled else { return nil }
            var format = CGPDFDataFormat.raw
            guard let copied = CGPDFStreamCopyData(stream, &format) else { warn("Raster image decompression failed; image was omitted."); return nil }
            let data = copied as Data
            guard data.count <= Self.pixelLimit * 3, !Task.isCancelled else {
                warn("Oversized decoded raster image; image was omitted."); return nil
            }
            if format == .jpegEncoded || format == .JPEG2000 {
                guard let source = CGImageSourceCreateWithData(copied, [kCGImageSourceShouldCache: false] as CFDictionary),
                      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      (properties[kCGImagePropertyPixelWidth] as? Int) == width,
                      (properties[kCGImagePropertyPixelHeight] as? Int) == height,
                      let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary),
                      image.width == width, image.height == height,
                      image.alphaInfo == .none || image.alphaInfo == .noneSkipFirst || image.alphaInfo == .noneSkipLast else {
                    warn("Encoded raster dimensions, alpha or codec are unsupported; image was omitted."); return nil
                }
                return image
            }
            guard format == .raw, data.count == width * height * components,
                  let provider = CGDataProvider(data: copied),
                  let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: components * 8,
                                      bytesPerRow: width * components, space: space,
                                      bitmapInfo: [], provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
                warn("Unsupported raster encoding or decoded byte count; image was omitted."); return nil
            }
            return image
        }

        /// Bake only this object's quarter-turn/reflection/crop into its PNG, not surrounding page content.
        func png(_ image: CGImage, transform: CGAffineTransform, bounds: CGRect) -> Data? {
            let full = CGRect(x: 0, y: 0, width: 1, height: 1).applying(transform)
            let turned = abs(transform.a) < 0.000001
            let fullWidth = turned ? image.height : image.width
            let fullHeight = turned ? image.width : image.height
            let width = max(1, Int(ceil(CGFloat(fullWidth) * bounds.width / full.width)))
            let height = max(1, Int(ceil(CGFloat(fullHeight) * bounds.height / full.height)))
            guard width <= Self.pixelLimit, height <= Self.pixelLimit / width,
                  let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                warn("Raster image output allocation limit reached; image was omitted."); return nil
            }
            context.scaleBy(x: CGFloat(width) / bounds.width, y: CGFloat(height) / bounds.height)
            context.translateBy(x: -bounds.minX, y: -bounds.minY)
            context.concatenate(transform)
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            guard !Task.isCancelled, let raster = context.makeImage() else { return nil }
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else {
                warn("PNG image encoding failed; image was omitted."); return nil
            }
            CGImageDestinationAddImage(destination, raster, nil)
            guard CGImageDestinationFinalize(destination) else { warn("PNG image encoding failed; image was omitted."); return nil }
            return data as Data
        }
    }
}
