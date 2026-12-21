import SwiftUI
#if canImport(Translation)
import Translation
#endif

/// Phase 23b/c: the define/translate card — the dictionary half plus the offline Apple translation.
/// Fully offline — nothing here touches the network.
struct TranslateCardView: View {
    let request: TranslateRequest
    let dictionary: DictionaryCardModel?
    @State private var target: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: dictionary?.headword ?? request.text)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(1)
            if let dictionary, !dictionary.senses.isEmpty {
                ForEach(dictionary.senses, id: \.self) { sense in
                    Text(verbatim: sense).font(.system(size: 12)).foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("No definition found").font(.system(size: 12)).foregroundColor(.secondary)
            }
            Divider().opacity(0.3)
            TranslationTargetPicker(target: $target)
            TranslationSection(text: request.text, target: target)
        }
        .padding(14)
        .frame(width: 320, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
    }
}

/// Shared translation rendering. A new input gets its own view lifetime, so an
/// old SwiftUI translation task cannot publish into the current request.
struct TranslationSection: View {
    let text: String
    var source: String? = nil
    var target: String? = nil
    var onResult: (String, String, String) -> Void = { _, _, _ in }

    var body: some View {
        let input = TranslationInput(text: text, source: source, target: target)
        Group {
            #if canImport(Translation)
            if #available(macOS 15.0, *) {
                TranslationSessionView(input: input, onResult: onResult).id(input)
            } else {
                Text("Unavailable on this macOS")
            }
            #else
            Text("Unavailable on this macOS")
            #endif
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TranslationTargetPicker: View {
    @Binding var target: String?

    var body: some View {
        #if canImport(Translation)
        if #available(macOS 15.0, *) {
            SupportedTranslationPicker(target: $target)
        }
        #endif
    }
}

#if canImport(Translation)
@available(macOS 15.0, *)
private struct SupportedTranslationPicker: View {
    @Binding var target: String?
    @Environment(\.locale) private var locale
    @State private var languages: [String] = []

    var body: some View {
        Picker("Language", selection: $target) {
            Text("Automatic").tag(nil as String?)
            ForEach(languages, id: \.self) { code in
                Text(verbatim: locale.localizedString(forIdentifier: code) ?? code)
                    .tag(Optional(code))
            }
        }
        .task {
            let supported = await LanguageAvailability().supportedLanguages
            guard !Task.isCancelled else { return }
            languages = Array(Set(supported.map(\.minimalIdentifier))).sorted {
                let lhs = locale.localizedString(forIdentifier: $0) ?? $0
                let rhs = locale.localizedString(forIdentifier: $1) ?? $1
                return lhs.localizedCompare(rhs) == .orderedAscending
            }
        }
    }
}

@available(macOS 15.0, *)
private struct TranslationSessionView: View {
    let input: TranslationInput
    let onResult: (String, String, String) -> Void
    @State private var run = TranslationRun()
    @State private var configuration: TranslationSession.Configuration?
    @State private var active = false

    var body: some View {
        Group {
            switch run.phase {
            case .idle:
                if !input.isValid { Text("Unavailable") }
            case .loading:
                ProgressView().controlSize(.small)
            case .result(let output):
                Text(verbatim: output).font(.system(size: 13))
                    .fixedSize(horizontal: false, vertical: true)
            case .failed, .unsupported:
                HStack {
                    if run.phase == .unsupported {
                        Text("Unavailable")
                    } else {
                        Text("Failed")
                    }
                    Button("Retry") { start() }
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            active = true
            start()
        }
        .onDisappear {
            active = false
            run.cancel()
            configuration = nil
        }
        .translationTask(configuration) { session in
            guard active, !Task.isCancelled else { return }
            let id = run.begin()
            do {
                if let source = input.detectedSource, let target = input.target {
                    let status = await LanguageAvailability().status(
                        from: Locale.Language(identifier: source),
                        to: Locale.Language(identifier: target)
                    )
                    guard !Task.isCancelled, active else { return }
                    if status == .unsupported {
                        run.finish(id, with: .unsupported)
                        return
                    }
                }
                let response = try await session.translate(input.text)
                guard !Task.isCancelled, active else { return }
                if run.finish(id, with: .result(response.targetText)) {
                    onResult(response.targetText, response.sourceLanguage.minimalIdentifier,
                             response.targetLanguage.minimalIdentifier)
                }
            } catch {
                guard !Task.isCancelled, active else { return }
                run.finish(id, with: .failed)
            }
        }
    }

    private func start() {
        guard input.isValid else { return }
        run.cancel()
        if configuration != nil {
            configuration?.invalidate()
        } else {
            configuration = TranslationSession.Configuration(
                source: input.detectedSource.map { Locale.Language(identifier: $0) },
                target: input.target.map { Locale.Language(identifier: $0) }
            )
        }
    }
}
#endif

/// Floating selection action pill (Slice 2.2).
struct SelectionActionPillView: View {
    let actions: [SelectionAction]
    let onAction: (SelectionAction) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(actions) { action in
                Button {
                    onAction(action)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: action.symbol)
                            .font(.system(size: 10, weight: .semibold))
                        Text(verbatim: action.displayName)
                            .font(.system(size: 11, weight: .medium))
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Capsule().fill(.ultraThinMaterial))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14)))
        .shadow(color: Color.black.opacity(0.18), radius: 8, y: 3)
    }
}

struct SelectionPillContainerView: View {
    let request: TranslateRequest
    let dictionary: DictionaryCardModel?
    let actions: [SelectionAction]
    let onAction: (SelectionAction) -> Void
    @State private var showTranslateCard = false

    var body: some View {
        VStack(spacing: 8) {
            SelectionActionPillView(actions: actions) { action in
                if action == .translate {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                        showTranslateCard.toggle()
                    }
                } else {
                    onAction(action)
                }
            }

            if showTranslateCard {
                TranslateCardView(request: request, dictionary: dictionary)
                    .transition(.asymmetric(insertion: .scale(scale: 0.95).combined(with: .opacity), removal: .opacity))
            }
        }
    }
}
