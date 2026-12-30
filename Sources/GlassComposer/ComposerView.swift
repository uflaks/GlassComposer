//
//  ComposerView.swift
//  GlassComposer
//

import PhotosUI
import SwiftUI

/// Sizes shared by the composer's round controls so a caller-supplied
/// accessory lines up with the `+`, send and stop buttons.
enum ComposerMetrics {
    static let controlHeight: CGFloat = 44
}

/// A Liquid Glass chat composer: a growing
/// text field with dictation, an optional leading toggle (web search, say), an optional
/// `+` menu (Photos plus caller-supplied `ComposerPlusMenuButton` rows), an
/// optional accessory control between the field and the send button
/// (typically a `ComposerAccessoryMenu`), and a send button that turns into a
/// stop button while a turn is running when the caller provides `onStop`.
public struct ComposerView<MenuExtras: View, Accessory: View>: View {
    @Binding var text: String
    @Binding var selectedPhoto: PhotosPickerItem?
    @FocusState.Binding var isFocused: Bool
    var isRecording: Bool
    var isPreparingSpeech: Bool
    var isSending: Bool
    var showsAttachments: Bool
    var leadingToggle: ComposerToggle?
    var placeholder: String
    var errorMessage: String?
    var onSend: () -> Void
    var onStop: (() -> Void)?
    var onToggleSpeech: (() -> Void)?
    @ViewBuilder var menuExtras: () -> MenuExtras
    @ViewBuilder var accessory: () -> Accessory

    @Environment(\.composerIconTint) private var iconTint
    @State private var isPlusMenuExpanded = false
    @State private var plusMenuContentHeight: CGFloat = 0
    @State private var sendPulse = 0

    private let controlHeight = ComposerMetrics.controlHeight
    private let menuCornerRadius: CGFloat = 24
    private let menuAnimation = Animation.easeOut(duration: 0.16)

    /// - Parameters:
    ///   - text: The draft. Speech input writes into it as well.
    ///   - selectedPhoto: Bound to the Photos picker row; pass `.constant(nil)`
    ///     when `showsAttachments` is false.
    ///   - isFocused: Focus state of the text field.
    ///   - isRecording: Whether dictation is active (drives the mic icon).
    ///   - isPreparingSpeech: Dictation is asking for permission, downloading
    ///     a model or starting audio; the mic shows a spinner.
    ///   - isSending: Disables send while a turn is in flight. With `onStop`
    ///     set, the send button becomes a stop button instead.
    ///   - showsAttachments: Whether the `+` menu offers Photos.
    ///   - leadingToggle: An on/off control at the leading edge of the field,
    ///     or nil for none.
    ///   - placeholder: Text field placeholder.
    ///   - errorMessage: Shown above the field in red when non-nil.
    ///   - onSend: Called when the user sends; the caller reads `text`.
    ///   - onStop: Called from the stop button while `isSending`.
    ///   - onToggleSpeech: Start/stop dictation. Nil hides the mic button; use
    ///     that when the host does not declare the microphone usage string.
    ///   - menuExtras: Extra rows for the `+` menu, typically `ComposerPlusMenuButton`s.
    ///   - accessory: A control shown between the text field and the send
    ///     button, sized like the other round controls. Use
    ///     `ComposerAccessoryMenu` for a menu of quick actions.
    public init(
        text: Binding<String>,
        selectedPhoto: Binding<PhotosPickerItem?>,
        isFocused: FocusState<Bool>.Binding,
        isRecording: Bool,
        isPreparingSpeech: Bool = false,
        isSending: Bool = false,
        showsAttachments: Bool = true,
        leadingToggle: ComposerToggle? = nil,
        placeholder: String = ComposerView.defaultPlaceholder,
        errorMessage: String? = nil,
        onSend: @escaping () -> Void,
        onStop: (() -> Void)? = nil,
        onToggleSpeech: (() -> Void)? = nil,
        @ViewBuilder menuExtras: @escaping () -> MenuExtras,
        @ViewBuilder accessory: @escaping () -> Accessory
    ) {
        self._text = text
        self._selectedPhoto = selectedPhoto
        self._isFocused = isFocused
        self.isRecording = isRecording
        self.isPreparingSpeech = isPreparingSpeech
        self.isSending = isSending
        self.showsAttachments = showsAttachments
        self.leadingToggle = leadingToggle
        self.placeholder = placeholder
        self.errorMessage = errorMessage
        self.onSend = onSend
        self.onStop = onStop
        self.onToggleSpeech = onToggleSpeech
        self.menuExtras = menuExtras
        self.accessory = accessory
    }

    /// "Message", localized; the placeholder when none is given.
    public static var defaultPlaceholder: String { localized("Message") }

    private var canSend: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSending
    }

    private var showsStopButton: Bool {
        isSending && onStop != nil
    }

    // Decided by type: a `menuExtras` builder that is conditionally empty
    // still counts as present, so pass `showsAttachments: false` and no
    // `menuExtras` at all to drop the `+` button.
    private var showsPlusControl: Bool {
        showsAttachments || MenuExtras.self != EmptyView.self
    }

    private var showsAccessory: Bool {
        Accessory.self != EmptyView.self
    }

    public var body: some View {
        VStack(spacing: 8) {
            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(alignment: .bottom, spacing: 8) {
                if showsPlusControl {
                    plusControl
                }
                GlassEffectContainer(spacing: 8) {
                    HStack(alignment: .bottom, spacing: 8) {
                        messageField
                        if showsAccessory {
                            accessory()
                                .frame(width: controlHeight, height: controlHeight)
                        }
                        if showsStopButton {
                            stopButton
                        } else {
                            sendButton
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        // Hosts mount the composer over their scrolling content (`safeAreaInset`
        // over a List), so make the whole padded bounds hit-testable. Otherwise
        // touches in the padding and the gaps between controls fall through to
        // the rows scrolled beneath the glass. A clear shape behind the controls,
        // not `contentShape` on the composer: that would also confine hit testing
        // of everything inside to these bounds, and the `+` menu's panel opens
        // above them, so its rows could not be tapped.
        .background {
            Rectangle()
                .fill(.clear)
                .contentShape(Rectangle())
                .accessibilityHidden(true)
        }
        .background {
            if isPlusMenuExpanded {
                Color.black.opacity(0.18)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: dismissPlusMenu)
                    .padding(-2000)
                    .accessibilityHidden(true)
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: sendPulse)
        .sensoryFeedback(.selection, trigger: isPlusMenuExpanded)
        .sensoryFeedback(.selection, trigger: isRecording)
        .sensoryFeedback(.selection, trigger: leadingToggle?.isOn)
        .sensoryFeedback(.error, trigger: errorMessage) { _, newValue in
            newValue != nil
        }
        .onChange(of: isFocused) { _, focused in
            if focused {
                dismissPlusMenu()
            }
        }
        .onChange(of: selectedPhoto) { _, item in
            if item != nil {
                dismissPlusMenu()
            }
        }
    }

    private var plusControl: some View {
        plusButton
            // Mount behind the button so the + hit target is never covered by the panel.
            .background(alignment: .bottomLeading) {
                plusMenuPanel
                    .opacity(isPlusMenuExpanded ? 1 : 0)
                    .scaleEffect(isPlusMenuExpanded ? 1 : 0.94, anchor: .bottomLeading)
                    .offset(y: -(controlHeight + 10))
                    .allowsHitTesting(isPlusMenuExpanded)
                    .accessibilityHidden(!isPlusMenuExpanded)
            }
            .zIndex(1)
    }

    private var plusButton: some View {
        Button {
            withAnimation(menuAnimation) {
                isPlusMenuExpanded.toggle()
            }
        } label: {
            Image(systemName: "plus")
                .font(.body.weight(.semibold))
                .foregroundStyle(iconTint ?? Color.primary)
                .rotationEffect(.degrees(isPlusMenuExpanded ? 45 : 0))
                .frame(width: controlHeight, height: controlHeight)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular, in: .circle)
        .frame(width: controlHeight, height: controlHeight)
        .contentShape(Circle())
        .accessibilityLabel(isPlusMenuExpanded ? localized("Close menu") : localized("Open menu"))
    }

    private var plusMenuPanel: some View {
        let maxHeight: CGFloat = isFocused ? 210 : 320
        let panelHeight: CGFloat? = plusMenuContentHeight > 0 ? min(plusMenuContentHeight, maxHeight) : nil

        return ScrollView(.vertical, showsIndicators: plusMenuContentHeight > maxHeight) {
            VStack(alignment: .leading, spacing: 0) {
                if showsAttachments {
                    PhotosPicker(selection: $selectedPhoto, matching: .images) {
                        ComposerPlusMenuRowLabel(systemImage: "photo", title: localized("Photos"))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(localized("Photos"))
                }

                menuExtras()
            }
            .padding(.vertical, 6)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { newHeight in
                if newHeight > 0 {
                    plusMenuContentHeight = newHeight
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(minWidth: 220, alignment: .leading)
        .frame(height: panelHeight)
        .glassEffect(.regular, in: .rect(cornerRadius: menuCornerRadius, style: .continuous))
        .environment(\.dismissComposerPlusMenu, dismissPlusMenu)
    }

    private var messageField: some View {
        HStack(alignment: .center, spacing: 8) {
            if let leadingToggle {
                Button(action: leadingToggle.action) {
                    Image(systemName: leadingToggle.systemImage)
                        .font(.body.weight(.medium))
                        .foregroundStyle(
                            leadingToggle.isOn
                                ? (iconTint ?? Color.accentColor)
                                : (iconTint?.opacity(0.6) ?? Color.secondary)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(leadingToggle.accessibilityLabel)
                .accessibilityValue(leadingToggle.isOn ? localized("On") : localized("Off"))
                .accessibilityAddTraits(leadingToggle.isOn ? .isSelected : [])
            }

            TextField(placeholder, text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .focused($isFocused)
                .lineLimit(1...6)

            if let onToggleSpeech {
                Button(action: onToggleSpeech) {
                    if isPreparingSpeech {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: isRecording ? "mic.fill" : "mic")
                            .font(.body.weight(.medium))
                            .foregroundStyle(isRecording ? Color.accentColor : (iconTint ?? Color.primary))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    isRecording || isPreparingSpeech ? localized("Stop speech input") : localized("Start speech input")
                )
            }
        }
        .padding(.leading, leadingToggle == nil ? 16 : 12)
        .padding(.trailing, onToggleSpeech == nil ? 16 : 12)
        .padding(.vertical, 10)
        .frame(minHeight: controlHeight)
        .glassEffect(.regular, in: .rect(cornerRadius: controlHeight / 2, style: .continuous))
        // Return sends on macOS (Option-Return inserts a newline). On iOS a
        // vertical-axis field turns Return into a newline and never submits,
        // so sending there is the button or ⌘Return on a hardware keyboard.
        .onSubmit(send)
    }

    // Send and stop are drawn like the `+` button (plain style inside a
    // circular glass effect) instead of with `.buttonStyle(.glass)`, which is
    // a capsule on iOS but a rounded square on macOS and would sit next to
    // the round `+` and accessory controls with a different shape.
    private var sendButton: some View {
        Button(action: send) {
            Image(systemName: "arrow.up")
                .font(.body.weight(.semibold))
                .foregroundStyle(canSend ? (iconTint ?? Color.accentColor) : (iconTint ?? Color.primary))
                .frame(width: controlHeight, height: controlHeight)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular, in: .circle)
        .frame(width: controlHeight, height: controlHeight)
        .contentShape(Circle())
        .disabled(!canSend)
        .keyboardShortcut(.return, modifiers: .command)
        .accessibilityLabel(localized("Send"))
    }

    private var stopButton: some View {
        Button {
            onStop?()
        } label: {
            Image(systemName: "stop.fill")
                .font(.body.weight(.semibold))
                .foregroundStyle(iconTint ?? Color.primary)
                .frame(width: controlHeight, height: controlHeight)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular, in: .circle)
        .frame(width: controlHeight, height: controlHeight)
        .contentShape(Circle())
        .accessibilityLabel(localized("Stop"))
    }

    private func send() {
        guard canSend else { return }
        dismissPlusMenu()
        sendPulse += 1
        onSend()
    }

    private func dismissPlusMenu() {
        guard isPlusMenuExpanded else { return }
        withAnimation(menuAnimation) {
            isPlusMenuExpanded = false
        }
    }
}

extension ComposerView where Accessory == EmptyView {
    /// A composer with extra `+` menu rows and nothing between the field and
    /// the send button.
    public init(
        text: Binding<String>,
        selectedPhoto: Binding<PhotosPickerItem?>,
        isFocused: FocusState<Bool>.Binding,
        isRecording: Bool,
        isPreparingSpeech: Bool = false,
        isSending: Bool = false,
        showsAttachments: Bool = true,
        leadingToggle: ComposerToggle? = nil,
        placeholder: String = ComposerView.defaultPlaceholder,
        errorMessage: String? = nil,
        onSend: @escaping () -> Void,
        onStop: (() -> Void)? = nil,
        onToggleSpeech: (() -> Void)? = nil,
        @ViewBuilder menuExtras: @escaping () -> MenuExtras
    ) {
        self.init(
            text: text,
            selectedPhoto: selectedPhoto,
            isFocused: isFocused,
            isRecording: isRecording,
            isPreparingSpeech: isPreparingSpeech,
            isSending: isSending,
            showsAttachments: showsAttachments,
            leadingToggle: leadingToggle,
            placeholder: placeholder,
            errorMessage: errorMessage,
            onSend: onSend,
            onStop: onStop,
            onToggleSpeech: onToggleSpeech,
            menuExtras: menuExtras,
            accessory: { EmptyView() }
        )
    }
}

extension ComposerView where MenuExtras == EmptyView {
    /// A composer with an accessory control between the field and the send
    /// button and no extra `+` menu rows. The `+` button still appears when
    /// `showsAttachments` is true.
    public init(
        text: Binding<String>,
        selectedPhoto: Binding<PhotosPickerItem?>,
        isFocused: FocusState<Bool>.Binding,
        isRecording: Bool,
        isPreparingSpeech: Bool = false,
        isSending: Bool = false,
        showsAttachments: Bool = true,
        leadingToggle: ComposerToggle? = nil,
        placeholder: String = ComposerView.defaultPlaceholder,
        errorMessage: String? = nil,
        onSend: @escaping () -> Void,
        onStop: (() -> Void)? = nil,
        onToggleSpeech: (() -> Void)? = nil,
        @ViewBuilder accessory: @escaping () -> Accessory
    ) {
        self.init(
            text: text,
            selectedPhoto: selectedPhoto,
            isFocused: isFocused,
            isRecording: isRecording,
            isPreparingSpeech: isPreparingSpeech,
            isSending: isSending,
            showsAttachments: showsAttachments,
            leadingToggle: leadingToggle,
            placeholder: placeholder,
            errorMessage: errorMessage,
            onSend: onSend,
            onStop: onStop,
            onToggleSpeech: onToggleSpeech,
            menuExtras: { EmptyView() },
            accessory: accessory
        )
    }
}

extension ComposerView where MenuExtras == EmptyView, Accessory == EmptyView {
    /// A composer without extra `+` menu rows or an accessory. The `+` button
    /// still appears when `showsAttachments` is true.
    public init(
        text: Binding<String>,
        selectedPhoto: Binding<PhotosPickerItem?>,
        isFocused: FocusState<Bool>.Binding,
        isRecording: Bool,
        isPreparingSpeech: Bool = false,
        isSending: Bool = false,
        showsAttachments: Bool = true,
        leadingToggle: ComposerToggle? = nil,
        placeholder: String = ComposerView.defaultPlaceholder,
        errorMessage: String? = nil,
        onSend: @escaping () -> Void,
        onStop: (() -> Void)? = nil,
        onToggleSpeech: (() -> Void)? = nil
    ) {
        self.init(
            text: text,
            selectedPhoto: selectedPhoto,
            isFocused: isFocused,
            isRecording: isRecording,
            isPreparingSpeech: isPreparingSpeech,
            isSending: isSending,
            showsAttachments: showsAttachments,
            leadingToggle: leadingToggle,
            placeholder: placeholder,
            errorMessage: errorMessage,
            onSend: onSend,
            onStop: onStop,
            onToggleSpeech: onToggleSpeech,
            menuExtras: { EmptyView() },
            accessory: { EmptyView() }
        )
    }
}

#Preview {
    @Previewable @FocusState var isFocused: Bool

    ComposerView(
        text: .constant(
            """
            Liquid glass composer with enough lines
            to check vertical padding stays comfortable
            when the field grows past a single row.
            """
        ),
        selectedPhoto: .constant(nil),
        isFocused: $isFocused,
        isRecording: false,
        leadingToggle: ComposerToggle(systemImage: "globe", isOn: true, accessibilityLabel: "Web search") {},
        errorMessage: nil,
        onSend: {},
        onToggleSpeech: {},
        menuExtras: {
            ComposerPlusMenuButton(systemImage: "gearshape", title: "Settings") {}
            ComposerPlusMenuButton(systemImage: "trash", title: "Clear", role: .destructive) {}
        },
        accessory: {
            ComposerAccessoryMenu(systemImage: "bolt", accessibilityLabel: "Quick prompts") {
                Button("Commit", systemImage: "checkmark.circle") {}
                Button("Run tests", systemImage: "checkmark.seal") {}
            }
        }
    )
    .frame(maxHeight: .infinity, alignment: .bottom)
}
