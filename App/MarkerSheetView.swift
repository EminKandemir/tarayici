import SwiftUI
import UIKit
import ScanCore

/// Kumpasla ölçülen iki çizginin (X ve Y, çizimde 140 mm) uzunluğu. Kâğıt fiziksel olduğu için
/// tüm taramalarda ortaktır; UserDefaults'ta saklanır.
enum MarkerPrint {
    private static let key = "markerSheet.bars"

    struct Bars: Codable, Equatable {
        var x: Double?
        var y: Double?
    }

    static func load() -> Bars {
        guard let data = UserDefaults.standard.data(forKey: key),
              let bars = try? JSONDecoder().decode(Bars.self, from: data)
        else { return Bars() }
        return bars
    }

    static func save(_ bars: Bars) {
        if let data = try? JSONEncoder().encode(bars) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// İki çizgi de ölçüldü mü? Ölçülmediyse ölçek çizim değerinden alınır (yazıcı sapması düzeltilmez).
    static var isMeasured: Bool {
        let bars = load()
        return (bars.x ?? 0) > 0 && (bars.y ?? 0) > 0
    }

    static func scale() -> MarkerSheet.PrintScale {
        let bars = load()
        return MarkerSheet.printScale(barX: bars.x, barY: bars.y)
    }
}

/// A4 işaretçi PDF'i, iki sayfa. Ölçüler `MarkerSheet` yerleşiminden, 1 mm = 72 / 25,4 pt.
enum MarkerSheetPDF {
    private static let mm: Double = 72 / 25.4

    static func data() -> Data {
        let page = CGRect(x: 0, y: 0, width: MarkerSheet.pageWidth * mm, height: MarkerSheet.pageHeight * mm)
        return UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            drawSheetPage(context.cgContext)
            context.beginPage()
            drawStripPage(context.cgContext)
        }
    }

    private static func point(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: x * mm, y: y * mm)
    }

    private static func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> CGRect {
        CGRect(x: x * mm, y: y * mm, width: width * mm, height: height * mm)
    }

    // MARK: - Sayfa 1: kâğıt

    private static func drawSheetPage(_ cg: CGContext) {
        var rng = SeededGenerator(seed: 20261231)
        drawDots(cg, count: 1300, xRange: 12...198, yRange: 20...278, rng: &rng) { x, y in
            isNearTag(x, y, tags: MarkerSheet.tags) || isNearBar(x, y, MarkerSheet.barX) || isNearBar(x, y, MarkerSheet.barY)
        }
        for tag in MarkerSheet.tags {
            drawTag(tag, in: cg)
        }
        drawBar(MarkerSheet.barX, label: "X çizgisi: 140 mm olmalı, kumpasla ölç", in: cg)
        drawBar(MarkerSheet.barY, label: "Y çizgisi: 140 mm", in: cg)
        text("Tarayıcı işaretçi kâğıdı (1/2)", size: 13, bold: true, at: point(46, 6), in: cg)
        text(
            "Ölçek %100 (Gerçek boyut) bas. Sert, düz bir zemine yapıştır. X ve Y çizgilerinin uç çentikleri arasını kumpasla ölçüp uygulamaya gir. Nesneyi ortaya koy.",
            size: 7, bold: false, in: rect(46, 12, 118, 7.5), cg: cg
        )
    }

    // MARK: - Sayfa 2: şeritler

    private static func drawStripPage(_ cg: CGContext) {
        var rng = SeededGenerator(seed: 20270101)
        let half = MarkerSheet.stripWidth / 2
        for strip in MarkerSheet.strips {
            let x0 = strip.a.x - half
            drawDots(cg, count: 420, xRange: (x0 + 2)...(x0 + MarkerSheet.stripWidth - 2),
                     yRange: (MarkerSheet.stripTop + 2)...(MarkerSheet.stripBottom - 2), rng: &rng) { x, y in
                isNearTag(x, y, tags: [strip.a, strip.b])
            }
            drawTag(strip.a, in: cg)
            drawTag(strip.b, in: cg)
            cg.setStrokeColor(UIColor.black.cgColor)
            cg.setLineWidth(CGFloat(0.2 * mm))
            cg.setLineDash(phase: 0, lengths: [CGFloat(2 * mm), CGFloat(1.5 * mm)])
            cg.stroke(rect(x0, MarkerSheet.stripTop, MarkerSheet.stripWidth, MarkerSheet.stripBottom - MarkerSheet.stripTop))
            cg.setLineDash(phase: 0, lengths: [])
        }
        text("İşaretçi şeritleri (2/2)", size: 8, bold: true, in: rect(86, 112, 38, 12), cg: cg)
        text(
            "Kesik çizgiden kes. Her şeridi sert, düz bir çıtaya ya da cetvele yapıştır; bükülmesin. Kâğıdın sığmadığı yerde (araç içi) parçanın yanına, mümkünse farklı yüksekliklere koy. Uygulamadaki X / Y ölçüleri şeritler için de geçerlidir (aynı yazıcı, aynı ayar).",
            size: 7, bold: false, in: rect(86, 127, 38, 60), cg: cg
        )
    }

    // MARK: - Çizim parçaları

    /// AprilTag: beyaz boşluk, siyah kare, üstüne beyaz hücreler. Beyaz hücreler hem satır hem
    /// sütun boyunca birleşik dikdörtgenlerle çizilir; komşu hücreler arasında ince siyah çizgi kalmaz.
    private static func drawTag(_ tag: MarkerSheet.Tag, in cg: CGContext) {
        guard let cells = AprilTag36h11.cells(id: tag.id) else { return }
        let half = MarkerSheet.tagSize / 2
        let foot = MarkerSheet.tagFootprint / 2
        let cell = MarkerSheet.cellSize
        let left = tag.x - half
        let top = tag.y - half
        cg.setFillColor(UIColor.white.cgColor)
        cg.fill(rect(tag.x - foot, tag.y - foot, MarkerSheet.tagFootprint, MarkerSheet.tagFootprint))
        cg.setFillColor(UIColor.black.cgColor)
        cg.fill(rect(left, top, MarkerSheet.tagSize, MarkerSheet.tagSize))
        cg.setFillColor(UIColor.white.cgColor)
        let n = cells.count
        for row in 0..<n {
            var col = 0
            while col < n {
                guard cells[row][col] else {
                    col += 1
                    continue
                }
                var end = col
                while end + 1 < n, cells[row][end + 1] { end += 1 }
                cg.fill(rect(left + Double(col) * cell, top + Double(row) * cell, Double(end - col + 1) * cell, cell))
                col = end + 1
            }
        }
        for col in 0..<n {
            var row = 0
            while row < n {
                guard cells[row][col] else {
                    row += 1
                    continue
                }
                var end = row
                while end + 1 < n, cells[end + 1][col] { end += 1 }
                cg.fill(rect(left + Double(col) * cell, top + Double(row) * cell, cell, Double(end - row + 1) * cell))
                row = end + 1
            }
        }
        text("\(tag.id)", size: 6, bold: false, at: point(tag.x - foot + 0.5, tag.y + foot + 0.3), in: cg)
    }

    /// Kumpas çizgisi: ince çizgi ve iki uçta dik çentik. Ölçü çentikler arasından alınır.
    private static func drawBar(_ bar: MarkerSheet.Bar, label: String, in cg: CGContext) {
        let horizontal = bar.y0 == bar.y1
        let tick = 4.0
        cg.setStrokeColor(UIColor.black.cgColor)
        cg.setLineWidth(CGFloat(0.2 * mm))
        cg.move(to: point(bar.x0, bar.y0))
        cg.addLine(to: point(bar.x1, bar.y1))
        for (x, y) in [(bar.x0, bar.y0), (bar.x1, bar.y1)] {
            if horizontal {
                cg.move(to: point(x, y - tick))
                cg.addLine(to: point(x, y + tick))
            } else {
                cg.move(to: point(x - tick, y))
                cg.addLine(to: point(x + tick, y))
            }
        }
        cg.strokePath()
        if horizontal {
            text(label, size: 6, bold: false, at: point(bar.x0 + 3, bar.y0 + 0.8), in: cg)
        } else {
            text(label, size: 6, bold: false, at: point(bar.x0 + 1.5, bar.y0 + 5), in: cg)
        }
    }

    private static func isNearTag(_ x: Double, _ y: Double, tags: [MarkerSheet.Tag]) -> Bool {
        let reach = MarkerSheet.tagFootprint / 2 + 2.5
        return tags.contains { abs($0.x - x) < reach && abs($0.y - y) < reach }
    }

    private static func isNearBar(_ x: Double, _ y: Double, _ bar: MarkerSheet.Bar) -> Bool {
        let pad = 6.0
        return x > min(bar.x0, bar.x1) - pad && x < max(bar.x0, bar.x1) + pad
            && y > min(bar.y0, bar.y1) - pad && y < max(bar.y0, bar.y1) + pad
    }

    /// Hizalamaya yardım eden rastgele gri noktalar (sabit tohum: her PDF aynı).
    private static func drawDots(
        _ cg: CGContext, count: Int, xRange: ClosedRange<Double>, yRange: ClosedRange<Double>,
        rng: inout SeededGenerator, skip: (Double, Double) -> Bool
    ) {
        cg.setFillColor(UIColor(white: 0.45, alpha: 1).cgColor)
        var placed = 0
        var attempts = 0
        while placed < count, attempts < count * 20 {
            attempts += 1
            let x = Double.random(in: xRange, using: &rng)
            let y = Double.random(in: yRange, using: &rng)
            if skip(x, y) { continue }
            let r = Double.random(in: 0.4...1.3, using: &rng)
            cg.fillEllipse(in: rect(x - r, y - r, 2 * r, 2 * r))
            placed += 1
        }
    }

    private static func text(_ string: String, size: CGFloat, bold: Bool, at origin: CGPoint, in cg: CGContext) {
        NSAttributedString(string: string, attributes: attributes(size: size, bold: bold)).draw(at: origin)
    }

    private static func text(_ string: String, size: CGFloat, bold: Bool, in box: CGRect, cg: CGContext) {
        NSAttributedString(string: string, attributes: attributes(size: size, bold: bold)).draw(in: box)
    }

    private static func attributes(size: CGFloat, bold: Bool) -> [NSAttributedString.Key: Any] {
        [
            .font: bold ? UIFont.boldSystemFont(ofSize: size) : UIFont.systemFont(ofSize: size),
            .foregroundColor: bold ? UIColor.black : UIColor.darkGray,
        ]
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

/// İşaretçi kâğıdını paylaşma/yazdırma ve iki kumpas ölçüsünü girme ekranı.
struct MarkerSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var xText = ""
    @State private var yText = ""
    @State private var shared: SharedFile?
    @State private var errorMessage: String?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section("1. Kâğıdı bas") {
                    Text("PDF iki sayfa: 1. sayfa parçanın altına konan kâğıt, 2. sayfa kesilip çıtaya yapıştırılan iki şerit. Yazıcı ayarında ölçeği %100 / Gerçek boyut seç. Kâğıdı sert, düz bir zemine (köpük levha, cam, sert karton) yapıştır.")
                        .font(.footnote)
                    Button("PDF'yi paylaş / yazdır") { sharePDF() }
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(.red)
                    }
                }
                Section("2. İki çizgiyi kumpasla ölç (mm)") {
                    Text("1. sayfadaki X ve Y çizgilerinin uç çentikleri arasını ölç. Yazıcının iki yöndeki sapması bu iki sayıdan düzeltilir.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    row("X çizgisi", text: $xText)
                    row("Y çizgisi", text: $yText)
                }
                Section("3. Kullanım") {
                    Text("Masada: nesneyi 1. sayfanın ortasına koy; çevredeki etiketlerin çoğu fotoğraflarda görünsün. Araç içinde: şeritleri parçanın yanına, mümkünse farklı yüksekliklere koy. Etiketler çekim boyunca kımıldamasın. \"PC'de hassas model\" bu ölçüleri kendisi gönderir.")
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
            .onChange(of: xText) { save() }
            .onChange(of: yText) { save() }
            .sheet(item: $shared) { file in
                ActivityView(url: file.url)
            }
        }
    }

    private func row(_ title: String, text: Binding<String>) -> some View {
        let nominal = MarkerSheet.barLength
        let value = parseDecimal(text.wrappedValue)
        let suspicious = value.map { abs($0 - nominal) / nominal > 0.03 } ?? false
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                TextField(String(format: "≈ %.0f", nominal), text: text)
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

    private static func format(_ value: Double?) -> String {
        guard let value, value > 0 else { return "" }
        return value.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "tr_TR")))
    }

    private func load() {
        let bars = MarkerPrint.load()
        xText = Self.format(bars.x)
        yText = Self.format(bars.y)
    }

    private func save() {
        func positive(_ text: String) -> Double? {
            guard let value = parseDecimal(text), value > 0 else { return nil }
            return value
        }
        MarkerPrint.save(.init(x: positive(xText), y: positive(yText)))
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
