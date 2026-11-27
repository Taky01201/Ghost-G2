// A live 1:1 preview of the lens (576 x 288) on the phone, and the same frames sent to Ghost PC so its window can
// show them. Drawn from exactly the boxes, texts and pictures Ghost sends to the glasses; the text uses the system
// font (the glasses' own font isn't available), so letters look a little different, but positions and line
// breaks are the real ones.
import SwiftUI
import UIKit

struct LensPreview: View {
    let elements: [LensElement]
    private static let green = Color(red: 0.35, green: 1.0, blue: 0.45)

    var body: some View {
        Canvas { ctx, size in
            let k = size.width / 576
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
            for el in elements {
                let r = CGRect(x: CGFloat(el.x) * k, y: CGFloat(el.y) * k, width: CGFloat(el.w) * k, height: CGFloat(el.h) * k)
                switch el.kind {
                case .image:
                    if let b64 = el.data, let data = Data(base64Encoded: b64), let img = UIImage(data: data) {
                        ctx.drawLayer { layer in
                            layer.addFilter(.colorMultiply(Self.green))
                            layer.draw(Image(uiImage: img), in: r)
                        }
                    }
                case .text, .rect:
                    if el.border > 0 {
                        let path = Path(roundedRect: r.insetBy(dx: CGFloat(el.border) * k / 2, dy: CGFloat(el.border) * k / 2),
                                        cornerRadius: CGFloat(el.radius) * k)
                        ctx.stroke(path, with: .color(Self.green), lineWidth: max(1, CGFloat(el.border) * k))
                    }
                    guard let text = el.text, !text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                    ctx.drawLayer { layer in   // the clip only lives inside this layer
                        layer.clip(to: Path(r))
                        for (i, line) in text.components(separatedBy: "\n").enumerated() {
                            let y = r.minY + (4 + CGFloat(i) * 27) * k
                            if y > r.maxY { break }
                            layer.draw(Text(line).font(.system(size: 19 * k)).foregroundStyle(Self.green),
                                       at: CGPoint(x: r.minX + 4 * k, y: y), anchor: .topLeading)
                        }
                    }
                }
            }
        }
        .aspectRatio(2, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
