import SwiftUI

struct ConsoleView: View {
    @ObservedObject var browser: BrowserModel
    @Binding var expanded: Bool
    @Binding var height: CGFloat
    var onClose: () -> Void

    @State private var input = ""
    @State private var dragStartHeight: CGFloat?

    var body: some View {
        VStack(spacing: 0) {
            header
            if expanded {
                Divider()
                logView
                Divider()
                inputBar
            }
        }
        .frame(height: expanded ? height : nil)
        .background(Color(.secondarySystemBackground))
    }

    /// Шапка: тап — свернуть/развернуть, тянуть вверх/вниз — менять высоту, крестик — закрыть.
    private var header: some View {
        HStack(spacing: 14) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.up")
                        .font(.footnote.weight(.semibold))
                    Text("Консоль").font(.headline)
                    if !expanded, let last = browser.console.last {
                        ConsoleLineView(line: last, singleLine: true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)

            if expanded {
                Button("Очистить") { browser.console.removeAll() }
                    .font(.subheadline)
            }
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .padding(6)
            }
        }
        .padding(.horizontal)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .overlay(alignment: .top) {
            if expanded {
                Capsule()
                    .fill(Color.secondary.opacity(0.4))
                    .frame(width: 36, height: 5)
                    .padding(.top, 3)
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 8)
                .onChanged { value in
                    guard expanded else { return }
                    let start = dragStartHeight ?? height
                    dragStartHeight = start
                    height = min(max(start - value.translation.height, 140), 620)
                }
                .onEnded { value in
                    dragStartHeight = nil
                    // Резкий свайп вниз — свернуть
                    if value.predictedEndTranslation.height > 200 {
                        withAnimation(.easeInOut(duration: 0.2)) { expanded = false }
                    }
                }
        )
    }

    private var logView: some View {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(browser.console) { line in
                            ConsoleLineView(line: line)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(line.id)
                        }
                    }
                    .padding(8)
                }
                .onChange(of: browser.console.count) { _ in
                    if let last = browser.console.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
    }

    private var inputBar: some View {
            HStack(alignment: .bottom, spacing: 8) {
                CodeEditor(text: $input, fontSize: 13)
                    .frame(height: 64)
                    .overlay(alignment: .topLeading) {
                        if input.isEmpty {
                            Text("JS-код для этой страницы…")
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }
                    .background(Color(.systemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                Button {
                    browser.run(input)
                    input = ""
                } label: {
                    Image(systemName: "play.fill")
                        .font(.title3)
                        .padding(10)
                }
                .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(8)
    }
}

/// Строка консоли: значок + текст.
struct ConsoleLineView: View {
    let line: ConsoleLine
    var singleLine = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if let icon = line.icon {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 12)
            }
            Text(line.text)
                .font(.system(.caption, design: .monospaced))
                .lineLimit(singleLine ? 1 : nil)
                .textSelection(.enabled)
        }
        .foregroundStyle(line.color)
    }
}

/// Текстовое поле для кода: без автозамены кавычек, автокоррекции и заглавных букв.
struct CodeEditor: UIViewRepresentable {
    @Binding var text: String
    var fontSize: CGFloat = 14

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        tv.autocorrectionType = .no
        tv.autocapitalizationType = .none
        tv.smartQuotesType = .no
        tv.smartDashesType = .no
        tv.smartInsertDeleteType = .no
        tv.spellCheckingType = .no
        tv.backgroundColor = .clear
        tv.delegate = context.coordinator
        return tv
    }

    func updateUIView(_ tv: UITextView, context: Context) {
        context.coordinator.parent = self
        if tv.text != text { tv.text = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: CodeEditor
        init(_ parent: CodeEditor) { self.parent = parent }
        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
        }
    }
}
