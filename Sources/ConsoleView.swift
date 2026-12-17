import SwiftUI

struct ConsoleView: View {
    @ObservedObject var browser: BrowserModel
    @State private var input = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Консоль").font(.headline)
                Spacer()
                Button("Очистить") { browser.console.removeAll() }
                    .font(.subheadline)
            }
            .padding(.horizontal)
            .padding(.vertical, 6)

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(browser.console) { line in
                            Text(line.prefix + line.text)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(line.color)
                                .textSelection(.enabled)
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

            Divider()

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
        .background(Color(.secondarySystemBackground))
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
