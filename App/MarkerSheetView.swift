import SwiftUI
import UIKit
import ScanCore

/// Kullanıcının kumpasla ölçtüğü işaretçi mesafeleri. Kâğıt fiziksel olduğu için tüm
/// taramalarda ortaktır; UserDefaults'ta "1-2" -> mm sözlüğü olarak saklanır.
enum MarkerDistances {
    private static let key = "markerSheet.distances"

    static func load() -> [MarkerSheet.Pair: Double] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let raw = try? JSONDecoder().decode([String: Double].self, from: data)
        else { return [:] }
        var result: [MarkerSheet.Pair: Double] = [:]
        for pair in MarkerSheet.pairs {
            if let value = raw[pair.key], value > 0 { result[pair] = value }
        }
        return result
    }

    static func save(_ distances: [MarkerSheet.Pair: Double]) {
        let raw = Dictionary(uniqueKeysWithValues: distances.map { ($0.key.key, $0.value) })
        if let data = try? JSONEncoder().encode(raw) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

/// A4 işaretçi kâğıdı PDF'i. Ölçüler `MarkerSheet` yerleşiminden, 1 mm = 72 / 25,4 pt.
enum MarkerSheetPDF {
    private static let mm: CGFloat = 72 / 25.4

    static func data() -> Data {
        let page = CGRect(x: 0, y: 0, width: MarkerSheet.pageWidth * mm, height: MarkerSheet.pageHeight * mm)
        return UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            let cg = context.cgContext
            drawDots(cg)
            for target in MarkerSheet.targets {
                drawTarget(target, in: cg)
            }
            drawText(cg)
        }
    }

    private static func point(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: x * mm, y: y * mm)
    }

    /// Hizalamaya yardım eden rastgele gri noktalar (sabit tohum: her PDF aynı).
    private static func drawDots(_ cg: CGContext) {
        var rng = SeededGenerator(seed: 20261212)
        cg.setFillColor(UIColor(white: 0.45, alpha: 1).cgColor)
        var placed = 0
        while placed < 1400 {
            let x = Double.random(in: 12...198, using: &rng)
            let y = Double.random(in: 30...276, using: &rng)
            let nearTarget = MarkerSheet.targets.contains { t in
                let dx = t.x - x, dy = t.y - y
                return dx * dx + dy * dy < 15 * 15
            }
            if nearTarget { continue }
            let r = Double.random(in: 0.4...1.3, using: &rng)
            cg.fillEllipse(in: CGRect(x: (x - r) * mm, y: (y - r) * mm, width: 2 * r * mm, height: 2 * r * mm))
            placed += 1
        }
    }

    /// Daire içinde karşılıklı iki siyah çeyrek; merkez çeyreklerin kesiştiği nokta.
    /// Kumpas ucunu yerleştirmek için daireden taşan ince artı çizgileri.
    private static func drawTarget(_ t: MarkerSheet.Target, in cg: CGContext) {
        let c = point(t.x, t.y)
        let r = MarkerSheet.targetRadius * mm
        cg.setFillColor(UIColor.white.cgColor)
        cg.fillEllipse(in: CGRect(x: c.x - r - 2 * mm, y: c.y - r - 2 * mm, width: 2 * r + 4 * mm, height: 2 * r + 4 * mm))
        cg.setFillColor(UIColor.black.cgColor)
        for start in [CGFloat.pi, 0] {
            cg.move(to: c)
            cg.addArc(center: c, radius: r, startAngle: start, endAngle: start + .pi / 2, clockwise: false)
            cg.closePath()
            cg.fillPath()
        }
        cg.setStrokeColor(UIColor.black.cgColor)
        cg.setLineWidth(0.25 * mm)
        cg.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        cg.setLineWidth(0.15 * mm)
        let reach = r + 3 * mm
        cg.move(to: CGPoint(x: c.x - reach, y: c.y))
        cg.addLine(to: CGPoint(x: c.x + reach, y: c.y))
        cg.move(to: CGPoint(x: c.x, y: c.y - reach))
        cg.addLine(to: CGPoint(x: c.x, y: c.y + reach))
        cg.strokePath()

        let label = NSAttributedString(string: "\(t.id)", attributes: [
            .font: UIFont.boldSystemFont(ofSize: 18),
            .foregroundColor: UIColor.black,
        ])
        label.draw(at: CGPoint(x: c.x + r + 3 * mm, y: c.y - r - 3 * mm))
    }

    private static func drawText(_ cg: CGContext) {
        let title = NSAttributedString(string: "Tarayıcı işaretçi kâğıdı", attributes: [
            .font: UIFont.boldSystemFont(ofSize: 14), .foregroundColor: UIColor.black,
        ])
        title.draw(at: point(12, 8))
        let note = NSAttributedString(
            string: "Ölçek %100 (Gerçek boyut) bas. Sert, düz bir zemine yapıştır. Hedef merkezleri arasını kumpasla ölçüp uygulamaya gir.",
            attributes: [.font: UIFont.systemFont(ofSize: 8), .foregroundColor: UIColor.darkGray]
        )
        note.draw(in: CGRect(origin: point(12, 15), size: CGSize(width: 186 * mm, height: 10 * mm)))

        // Baskı kontrol çizgisi
        let y = 286.0
        let x0 = (MarkerSheet.pageWidth - MarkerSheet.checkBarLength) / 2
        cg.setStrokeColor(UIColor.black.cgColor)
        cg.setLineWidth(0.3 * mm)
        cg.move(to: point(x0, y))
        cg.addLine(to: point(x0 + MarkerSheet.checkBarLength, y))
        for i in 0...10 {
            let x = x0 + Double(i) * MarkerSheet.checkBarLength / 10
            cg.move(to: point(x, y - (i % 5 == 0 ? 3 : 1.5)))
            cg.addLine(to: point(x, y))
        }
        cg.strokePath()
        let bar = NSAttributedString(string: "Bu çizgi 100 mm olmalı", attributes: [
            .font: UIFont.systemFont(ofSize: 7), .foregroundColor: UIColor.darkGray,
        ])
        bar.draw(at: point(x0, y + 1.5))
    }
}

/// Basit, tekrarlanabilir rastgele sayı üreteci (SplitMix64).
private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private struct SharedFile: Identifiable {
    let id = UUID()
    let url: URL
}

/// İşaretçi kâğıdını paylaşma/yazdırma ve kumpas mesafelerini girme ekranı.
struct MarkerSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var texts: [String: String] = [:]
    @State private var shared: SharedFile?
    @State private var errorMessage: String?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section("1. Kâğıdı bas") {
                    Text("PDF'yi yazdır. Yazıcı ayarında ölçeği %100 / Gerçek boyut seç. Alttaki çizgi 100 mm çıkmalı. Kâğıdı sert, düz bir zemine (köpük levha, cam, sert karton) yapıştır.")
                        .font(.footnote)
                    Button("PDF'yi paylaş / yazdır") { sharePDF() }
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(.red)
                    }
                }
                Section("2. Mesafeleri kumpasla ölç (mm)") {
                    Text("Hedef merkezi, iki siyah çeyreğin kesiştiği noktadır. İki merkez arasını ölç.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    ForEach(MarkerSheet.pairs, id: \.self) { pair in
                        row(pair)
                    }
                }
                Section("3. Kullanım") {
                    Text("Nesneyi ortadaki 3 ve 4 numaralı hedeflerin arasına koy; hedefler fotoğraflarda görünsün. Dışa aktar → \"Fotoğrafları dışa aktar\" dediğinde bu mesafeler pakete eklenir.")
                        .font(.footnote)
                }
            }
            .navigationTitle("İşaretçi kâğıdı")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Kapat") { dismiss() }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Bitti") { focused = false }
                }
            }
            .onAppear(perform: load)
            .onChange(of: texts) { save() }
            .sheet(item: $shared) { file in
                ActivityView(url: file.url)
            }
        }
    }

    private func row(_ pair: MarkerSheet.Pair) -> some View {
        let nominal = MarkerSheet.nominalMillimeters(pair)
        let value = parseDecimal(texts[pair.key] ?? "")
        let suspicious = value.map { abs($0 - nominal) / nominal > 0.03 } ?? false
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(verbatim: "\(pair.a) – \(pair.b)")
                Spacer()
                TextField(String(format: "≈ %.0f", nominal), text: Binding(
                    get: { texts[pair.key] ?? "" },
                    set: { texts[pair.key] = $0 }
                ))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 110)
                .focused($focused)
            }
            if suspicious {
                Text("Çizimden %3'ten fazla farklı; tekrar ölç ya da baskı ölçeğini kontrol et.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    private func load() {
        let stored = MarkerDistances.load()
        var result: [String: String] = [:]
        for (pair, value) in stored {
            result[pair.key] = value.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "tr_TR")))
        }
        texts = result
    }

    private func save() {
        var distances: [MarkerSheet.Pair: Double] = [:]
        for pair in MarkerSheet.pairs {
            if let value = parseDecimal(texts[pair.key] ?? ""), value > 0 {
                distances[pair] = value
            }
        }
        MarkerDistances.save(distances)
    }

    private func sharePDF() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Tarayici_isaretci_A4.pdf")
        do {
            try MarkerSheetPDF.data().write(to: url, options: .atomic)
            errorMessage = nil
            shared = SharedFile(url: url)
            AppLog.shared.add("İşaretçi kâğıdı PDF'i hazırlandı")
        } catch {
            errorMessage = "PDF yazılamadı: \(error.localizedDescription)"
            AppLog.shared.add(errorMessage ?? "")
        }
    }
}
