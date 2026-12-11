#if DEBUG
import AppKit

/// Performans ölçümü (QA Faz 6): panelin listesini adım adım (60 Hz'lik bir kaydırmanın adımı kadar) sona ve
/// geri kaydırır; her adımda yerleşim + çizimin ana iş parçacığında ne kadar sürdüğünü ölçüp yazar.
/// 16,7 ms'yi aşan adım, gerçek kaydırmada kaçan bir kare demektir.
///
///     KD_OPEN_PANEL=completed KD_PERF_SCROLL=1 KD_ARCHIVE=… .build/…/KDDownloadManager
@MainActor
enum DebugScroll {
    static func run() {
        guard let panel = NSApp.windows.first(where: { $0 is PanelWindow }), let content = panel.contentView,
              let scrollView = largestScrollView(in: content) else {
            print("KDPERF scroll: kaydırma alanı bulunamadı")
            return
        }
        let clip = scrollView.contentView
        let step: CGFloat = 40
        var durations: [Double] = []
        func move(to y: CGFloat) {
            let start = CACurrentMediaTime()
            clip.scroll(to: NSPoint(x: 0, y: y))
            scrollView.reflectScrolledClipView(clip)
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.displayIfNeeded()
            CATransaction.flush()
            durations.append((CACurrentMediaTime() - start) * 1000)
        }
        var y: CGFloat = 0
        // Tembel liste sona yaklaştıkça uzar: her adımda belge yüksekliğini yeniden oku.
        while y < (scrollView.documentView?.frame.height ?? 0) - clip.bounds.height {
            y += step
            move(to: y)
        }
        let down = durations.count
        while y > 0 {
            y = max(0, y - step)
            move(to: y)
        }
        let sorted = durations.sorted()
        func percentile(_ p: Double) -> Double { sorted[min(sorted.count - 1, Int(Double(sorted.count) * p))] }
        let slow = durations.filter { $0 > 16.7 }.count
        print(String(format: "KDPERF scroll: steps=%d (down %d) height=%.0f p50=%.2fms p95=%.2fms max=%.2fms over16.7ms=%d",
                     durations.count, down,
                     scrollView.documentView?.frame.height ?? 0, percentile(0.5), percentile(0.95), sorted.last ?? 0, slow))
        fflush(stdout)
    }

    private static func largestScrollView(in view: NSView) -> NSScrollView? {
        var found: [NSScrollView] = []
        func walk(_ v: NSView) {
            if let s = v as? NSScrollView, s.hasVerticalScroller || (s.documentView?.frame.height ?? 0) > s.frame.height { found.append(s) }
            v.subviews.forEach(walk)
        }
        walk(view)
        return found.max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
    }
}
#endif
