import AVFoundation
import SwiftUI
import UIKit

/// App language: the one set on the hub ("fr" or "en"), kept here for offline launches.
enum Lang {
    static var en = UserDefaults.standard.string(forKey: "lang") != "fr"
    static var currency = "€"
    static var locale: Locale { Locale(identifier: en ? "en_GB" : "fr_FR") }
}

/// Picks the French or the English text according to the language setting.
func L(_ fr: String, _ en: String) -> String { Lang.en ? en : fr }

// Shared art direction for the hub, the e-ink screen and the app: black, white, a single red,
// dotted figures (Doto), Space Grotesk titles, Space Mono labels.

extension Color {
    static let ink = Color(uiColor: .label)
    static let paper = Color(uiColor: .systemBackground)
    static let accent = Color(red: 0xE5 / 255, green: 0x40 / 255, blue: 0x2A / 255)
    static let mute = Color(uiColor: .secondaryLabel)
}

extension Font {
    static func doto(_ size: CGFloat) -> Font { .custom("Doto-Black", size: size, relativeTo: .title) }
    static func title(_ size: CGFloat) -> Font { .custom("SpaceGrotesk-Bold", size: size) }
    static func bodyText(_ size: CGFloat = 16) -> Font { .custom("SpaceGrotesk-Medium", size: size) }
    static func mono(_ size: CGFloat = 12, bold: Bool = false) -> Font { .custom(bold ? "SpaceMono-Bold" : "SpaceMono-Regular", size: size) }
}

struct Caps: View {  // small label in spaced capitals
    let text: String
    var color: Color = .mute
    init(_ text: String, color: Color = .mute) { self.text = text; self.color = color }
    var body: some View {
        Text(text.uppercased()).font(.mono(11)).tracking(2).foregroundStyle(color)
    }
}

struct Pill: View {
    let text: String
    var body: some View {
        Text(text.uppercased()).font(.mono(12, bold: true)).tracking(1)
            .foregroundStyle(Color.paper).padding(.horizontal, 10).padding(.vertical, 4).background(Color.ink)
    }
}

struct TopBar<Trailing: View>: View {
    let pill: String
    var detail: String = ""
    @ViewBuilder var trailing: Trailing
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Pill(text: pill)
                Text(detail.uppercased()).font(.mono(12)).tracking(1).lineLimit(1)
                Spacer(minLength: 8)
                trailing
            }
            .padding(.horizontal, 20).frame(height: 54)
            Rectangle().fill(Color.ink).frame(height: 2)
        }
    }
}

struct StockBar: View {
    let fill: Double
    var color: Color = .ink
    var height: CGFloat = 14
    var body: some View {
        let full = Int((10 * fill).rounded())
        HStack(spacing: 3) {
            ForEach(0..<10, id: \.self) { i in
                Rectangle().fill(i < full ? color : .clear).overlay(Rectangle().strokeBorder(color, lineWidth: 1.5))
            }
        }
        .frame(height: height)
        .accessibilityLabel(L("Sachet rempli à \(Int(fill * 100)) %", "Bag \(Int(fill * 100))% full"))
    }
}

struct VerdictTag: View {
    let shot: Shot
    var body: some View {
        let ok = shot.verdict == 0
        Text(shot.verdictText.uppercased()).font(.mono(11, bold: true))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(ok ? Color.clear : Color.accent)
            .overlay(Rectangle().strokeBorder(ok ? Color.ink : Color.accent, lineWidth: 2))
            .foregroundStyle(Color.ink)
    }
}

struct BoxButtonStyle: ButtonStyle {
    var filled = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.mono(12, bold: true)).tracking(1).textCase(.uppercase)
            .padding(.horizontal, 14).frame(minHeight: 44)
            .foregroundStyle(filled ? Color.paper : Color.ink)
            .background(filled ? Color.ink : Color.paper)
            .overlay(Rectangle().strokeBorder(Color.ink, lineWidth: 2))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Thumbnail for the history, with the same origin as the detailed chart.
struct ShotThumbnail: View {
    let shot: Shot
    var body: some View {
        let trace = ExtractionTrace(shot)
        Canvas { context,size in
            let last = Double(trace.duration)
            let height = max(0,size.height-6)
            let yMax = max(40,(trace.mass.max() ?? 0)+2)
            func point(_ time: Double) -> CGPoint {
                CGPoint(x: 3 + max(0,size.width-6)*time/max(45,last+4),
                        y: 3 + height*(1-trace.massAt(time)/yMax))
            }
            var path = Path()
            path.move(to:point(0))
            for i in trace.mass.indices.dropFirst() { path.addLine(to:point(Double(i))) }
            context.stroke(path,with:.color(.ink),lineWidth:2)
            let dot = point(trace.stop ?? last)
            context.fill(Path(ellipseIn:CGRect(x:dot.x-3,y:dot.y-3,width:6,height:6)),with:.color(.accent))
        }
    }
}

extension UIImage {
    /// JPEG reduced to 1280 px a side: enough for a thumbnail and for the assistant.
    func reducedJPEG() -> Data? {
        let scale = min(1, 1280 / max(size.width, size.height))
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
            .jpegData(compressionQuality: 0.8)
    }
}

enum CameraAccess {
    /// Asks for camera access before opening it. Without this the preview stays black.
    /// The short wait lets iOS release the camera after a QR code scan.
    static func ready() async -> Bool {
        let granted = await AVCaptureDevice.requestAccess(for: .video)
        try? await Task.sleep(for: .milliseconds(600))
        return granted
    }
}

extension View {
    /// Message shown when camera access was refused.
    func cameraDeniedAlert(_ shown: Binding<Bool>) -> some View {
        alert(L("Appareil photo bloqué", "Camera blocked"), isPresented: shown) {
            Button(L("Ouvrir les réglages", "Open Settings")) {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            Button(L("Annuler", "Cancel"), role: .cancel) {}
        } message: {
            Text(L("Autorise l'appareil photo pour Café dans les réglages de l'iPhone.", "Allow camera access for Café in the iPhone settings."))
        }
    }
}

/// Camera (or photo library in the simulator). Returns a reduced JPEG.
struct CameraPicker: UIViewControllerRepresentable {
    let onImage: (Data) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                let side: CGFloat = 1280, scale = min(1, side / max(image.size.width, image.size.height))
                let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
                if let data = small.jpegData(compressionQuality: 0.8) { parent.onImage(data) }
            }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}

struct BrewNumber: View {
    let label: String
    let value: String
    var unit: String = ""
    var size: CGFloat = 40

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased()).font(.mono(12)).tracking(1)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.doto(size)).tracking(-1.5)
                if !unit.isEmpty { Text(unit).font(.mono(14)) }
            }
            .lineLimit(1).minimumScaleFactor(0.5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct ShotRating: View {
    @Environment(Hub.self) private var hub
    let shot: Shot

    var body: some View {
        let current = hub.rating(shot)
        ViewThatFits(in: .horizontal) {
            HStack { Caps(L("Goût", "Taste")); Spacer(); stars(current) }
            VStack(alignment: .leading) { Caps(L("Goût", "Taste")); stars(current) }
        }
    }

    private func stars(_ current: Int) -> some View {
        HStack(spacing: 0) {
            ForEach(1...5, id: \.self) { score in
                Button { hub.rate(shot, stars: current == score ? 0 : score) } label: {
                    Label(L("\(score) sur 5", "\(score) out of 5"), systemImage: score <= current ? "star.fill" : "star")
                        .labelStyle(.iconOnly).font(.title3).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(score == current ? .isSelected : [])
            }
        }
    }
}
