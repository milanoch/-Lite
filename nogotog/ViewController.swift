//
//  ViewController.swift
//  nogotog
//
//  Created by Milan on 26.04.2026.
//

import AVFoundation
import AudioToolbox
import Speech
import UIKit
import UserNotifications

enum VoiceEntryKind: String, CaseIterable, Codable {
    case task
    case goal
    case note
    case idea
    case event
    case password
    case reminder
    case other

    var title: String {
        switch self {
        case .task:
            return "Задача"
        case .goal:
            return "Цель"
        case .note:
            return "Заметка"
        case .idea:
            return "Идея"
        case .event:
            return "Событие"
        case .password:
            return "Пароли"
        case .reminder:
            return "Напоминание"
        case .other:
            return "Другое"
        }
    }
}

struct VoiceEntry: Codable, Identifiable {
    var id: UUID
    var text: String
    var kind: VoiceEntryKind
    var createdAt: Date
    var deadline: Date?
    var subtasks: [VoiceSubtask]
    var isCompleted: Bool

    init(id: UUID, text: String, kind: VoiceEntryKind, createdAt: Date, deadline: Date? = nil, subtasks: [VoiceSubtask] = [], isCompleted: Bool = false) {
        self.id = id
        self.text = text
        self.kind = kind
        self.createdAt = createdAt
        self.deadline = deadline
        self.subtasks = subtasks
        self.isCompleted = isCompleted
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case text
        case kind
        case createdAt
        case deadline
        case subtasks
        case isCompleted
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        text = try container.decode(String.self, forKey: .text)
        kind = try container.decode(VoiceEntryKind.self, forKey: .kind)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        deadline = try container.decodeIfPresent(Date.self, forKey: .deadline)
        subtasks = try container.decodeIfPresent([VoiceSubtask].self, forKey: .subtasks) ?? []
        isCompleted = try container.decodeIfPresent(Bool.self, forKey: .isCompleted) ?? false
    }

    var passwordParts: (service: String, password: String)? {
        guard kind == .password else {
            return nil
        }

        let parts = text.components(separatedBy: .newlines)
        let service = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let password = parts.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !service.isEmpty || !password.isEmpty else {
            return nil
        }

        return (service: service, password: password)
    }

    var cardDisplayText: String {
        passwordParts?.service ?? text
    }

    func passwordDetailText(isPasswordVisible: Bool) -> String {
        guard let passwordParts else {
            return text
        }

        let visiblePassword = isPasswordVisible ? passwordParts.password : String(repeating: "•", count: passwordParts.password.count)
        return "От: \(passwordParts.service)\nПароль: \(visiblePassword)"
    }
}

struct VoiceSubtask: Codable, Identifiable {
    var id: UUID
    var title: String
    var isDone: Bool

    init(id: UUID = UUID(), title: String, isDone: Bool = false) {
        self.id = id
        self.title = title
        self.isDone = isDone
    }
}

final class VoiceEntryStore {
    private let storageKey = "voiceEntries"
    private let defaults = UserDefaults.standard
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    func load() -> [VoiceEntry] {
        guard let data = defaults.data(forKey: storageKey),
              let entries = try? decoder.decode([VoiceEntry].self, from: data) else {
            return []
        }

        return entries.sorted { $0.createdAt > $1.createdAt }
    }

    func save(_ entries: [VoiceEntry]) {
        guard let data = try? encoder.encode(entries) else {
            return
        }

        defaults.set(data, forKey: storageKey)
    }
}

final class ReminderScheduler {
    private let center = UNUserNotificationCenter.current()

    func requestAuthorization() {
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func sync(entries: [VoiceEntry]) {
        for entry in entries {
            updateNotification(for: entry)
        }
    }

    func updateNotification(for entry: VoiceEntry) {
        let identifier = notificationIdentifier(for: entry.id)
        center.removePendingNotificationRequests(withIdentifiers: [identifier])

        guard !entry.isCompleted,
              entry.kind == .reminder,
              let deadline = entry.deadline,
              deadline.timeIntervalSinceNow > 1 else {
            return
        }

        let content = UNMutableNotificationContent()
        content.title = "Напоминание"
        content.body = entry.text
        content.sound = .default

        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: deadline)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        center.add(request)
    }

    func removeNotification(for entryID: UUID) {
        center.removePendingNotificationRequests(withIdentifiers: [notificationIdentifier(for: entryID)])
    }

    private func notificationIdentifier(for entryID: UUID) -> String {
        "reminder-\(entryID.uuidString)"
    }
}

final class EntryCardTransitioningDelegate: NSObject, UIViewControllerTransitioningDelegate {
    var sourceFrameProvider: (() -> CGRect?)?

    func animationController(forPresented presented: UIViewController, presenting: UIViewController, source: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        EntryCardPresentAnimator(sourceFrame: sourceFrameProvider?() ?? .zero)
    }

    func animationController(forDismissed dismissed: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        EntryCardDismissAnimator(destinationFrame: sourceFrameProvider?() ?? .zero)
    }
}

final class EntryCardPresentAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    private let backdropTag = 991_701
    private let sourceFrame: CGRect

    init(sourceFrame: CGRect) {
        self.sourceFrame = sourceFrame
    }

    func transitionDuration(using transitionContext: (any UIViewControllerContextTransitioning)?) -> TimeInterval {
        0.48
    }

    func animateTransition(using transitionContext: any UIViewControllerContextTransitioning) {
        guard let toViewController = transitionContext.viewController(forKey: .to),
              let toView = transitionContext.view(forKey: .to) else {
            transitionContext.completeTransition(false)
            return
        }

        let containerView = transitionContext.containerView
        let finalFrame = transitionContext.finalFrame(for: toViewController)
        let initialFrame = sourceFrame == .zero
            ? CGRect(x: containerView.bounds.midX - 80, y: containerView.bounds.midY - 70, width: 160, height: 140)
            : sourceFrame

        let backdropView = UIView(frame: containerView.bounds)
        backdropView.tag = backdropTag
        backdropView.backgroundColor = .black
        backdropView.alpha = 0
        containerView.addSubview(backdropView)
        toView.backgroundColor = .black
        toView.frame = initialFrame
        toView.layer.cornerRadius = 24
        toView.layer.cornerCurve = .continuous
        toView.clipsToBounds = true
        containerView.addSubview(toView)

        UIView.animate(
            withDuration: transitionDuration(using: transitionContext),
            delay: 0,
            usingSpringWithDamping: 0.9,
            initialSpringVelocity: 0.12,
            options: [.beginFromCurrentState, .curveEaseInOut]
        ) {
            backdropView.alpha = 1
            toView.frame = finalFrame
            toView.layer.cornerRadius = 0
        } completion: { finished in
            toView.frame = finalFrame
            toView.layer.cornerRadius = 0
            transitionContext.completeTransition(finished && !transitionContext.transitionWasCancelled)
        }
    }
}

final class EntryCardDismissAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    private let backdropTag = 991_701
    private let destinationFrame: CGRect

    init(destinationFrame: CGRect) {
        self.destinationFrame = destinationFrame
    }

    func transitionDuration(using transitionContext: (any UIViewControllerContextTransitioning)?) -> TimeInterval {
        0.36
    }

    func animateTransition(using transitionContext: any UIViewControllerContextTransitioning) {
        guard let fromView = transitionContext.view(forKey: .from) else {
            transitionContext.completeTransition(false)
            return
        }

        let containerView = transitionContext.containerView
        let targetFrame = destinationFrame == .zero
            ? CGRect(x: containerView.bounds.midX - 80, y: containerView.bounds.maxY - 120, width: 160, height: 120)
            : destinationFrame
        let backdropView = containerView.viewWithTag(backdropTag)

        UIView.animate(
            withDuration: transitionDuration(using: transitionContext),
            delay: 0,
            options: [.beginFromCurrentState, .curveEaseInOut]
        ) {
            backdropView?.alpha = 0
            fromView.frame = targetFrame
            fromView.layer.cornerRadius = 24
            fromView.alpha = 0.92
        } completion: { finished in
            let completed = finished && !transitionContext.transitionWasCancelled
            if completed {
                backdropView?.removeFromSuperview()
                fromView.removeFromSuperview()
            } else {
                backdropView?.alpha = 1
                fromView.alpha = 1
                fromView.layer.cornerRadius = 0
            }
            transitionContext.completeTransition(completed)
        }
    }
}

final class ViewController: UIViewController {
    private enum EntrySortMode {
        case natural
        case createdAscending
        case deadlineAscending
    }

    private let store = VoiceEntryStore()
    private let reminderScheduler = ReminderScheduler()
    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "ru_RU"))
    private let audioEngine = AVAudioEngine()
    private let statusLabel = UILabel()
    private let transcriptView = UITextView()
    private let recordButton = UIButton(type: .system)
    private let addTextButton = UIButton(type: .system)
    private let notesTitleLabel = UILabel()
    private let sortButton = UIButton(type: .system)
    private let selectionDeleteButton = UIControl()
    private let selectionDeleteGlassView = UIVisualEffectView()
    private let selectionDeleteTitleLabel = UILabel()
    private let selectionMenuButton = UIButton(type: .system)
    private let browsingActionsStackView = UIStackView()
    private let selectionActionsStackView = UIStackView()
    private let filterScrollView = UIScrollView()
    private let filterStackView = UIStackView()
    private let filterSelectionBubble = UIVisualEffectView()
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let emptyLabel = UILabel()
    private let floatingMainButton = UIButton(type: .system)
    private let floatingVoiceButton = UIButton(type: .system)
    private let floatingTextButton = UIButton(type: .system)
    private let deadlineFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var entries: [VoiceEntry] = []
    private var currentTranscript = ""
    private var speechAuthorized = false
    private var microphoneAuthorized = false
    private var isRecording = false
    private var selectedFilter: VoiceEntryKind?
    private var isCompletedFilterSelected = false
    private var currentSortMode: EntrySortMode = .natural
    private var isShowingCompletedActionsLayout = false
    private var isFloatingMenuExpanded = false
    private var isSelectionModeActive = false
    private var suppressedSelectionTapIndexPath: IndexPath?
    private var pendingDeleteEntryIDs = Set<UUID>()
    private var pendingDeleteIndexPaths = Set<IndexPath>()
    private var pendingDeleteLastTouchedIndexPath: IndexPath?
    private var dragEntryID: UUID?
    private var dragEntryIDs: [UUID] = []
    private var dragSourceIndexPath: IndexPath?
    private var dragSnapshotViews: [UIView] = []
    private weak var dragHoveredFilterButton: UIButton?
    private var isCategoryDragActive = false
    private var dragLastViewLocation = CGPoint.zero
    private var dragAutoScrollDirection: CGFloat = 0
    private var dragAutoScrollSpeed: CGFloat = 0
    private var dragAutoScrollDisplayLink: CADisplayLink?
    private var dragFilterVisualOffset: CGFloat = 0
    private var dragFilterTargetOffset: CGFloat = 0
    private var detailTransitionSourceFrame: CGRect?
    private let detailTransitionDelegate = EntryCardTransitioningDelegate()
    private let selectionFeedback = UISelectionFeedbackGenerator()
    private let softImpactFeedback = UIImpactFeedbackGenerator(style: .soft)
    private let lightImpactFeedback = UIImpactFeedbackGenerator(style: .light)
    private let rigidImpactFeedback = UIImpactFeedbackGenerator(style: .rigid)
    private let successFeedback = UINotificationFeedbackGenerator()
    private lazy var deleteSelectionGestureRecognizer: UILongPressGestureRecognizer = {
        let gesture = UILongPressGestureRecognizer(target: self, action: #selector(handleDeleteSelectionLongPress(_:)))
        gesture.minimumPressDuration = 0.35
        gesture.cancelsTouchesInView = false
        return gesture
    }()
    private var filterSelectionLeadingConstraint: NSLayoutConstraint?
    private var filterSelectionWidthConstraint: NSLayoutConstraint?
    private var notesTitleTrailingToBrowsingConstraint: NSLayoutConstraint?
    private var browsingActionsCenterYConstraint: NSLayoutConstraint?
    private var browsingActionsTopConstraint: NSLayoutConstraint?
    private var browsingActionsLeadingConstraint: NSLayoutConstraint?
    private var browsingActionsTrailingConstraint: NSLayoutConstraint?
    private var tableTopConstraint: NSLayoutConstraint?
    private let allFilterTag = -1
    private let completedFilterTag = -2

    override func viewDidLoad() {
        super.viewDidLoad()
        entries = store.load()
        reminderScheduler.sync(entries: entries)
        configureView()
        configureTableView()
        configureFilters()
        updateRecordButton()
        updateEmptyState()
        updateNotesTitle()
        prepareFeedbackGenerators()
        requestPermissions()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || navigationController?.isBeingDismissed == true {
            stopRecording(shouldSave: false)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateFilterSelectionBubble(animated: false)
    }

    private func configureView() {
        view.backgroundColor = .systemBackground
        title = "Голосовые записи"
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "О приложении", style: .plain, target: self, action: #selector(handleAboutButtonTap))
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = .preferredFont(forTextStyle: .headline)
        statusLabel.numberOfLines = 0
        statusLabel.text = "Разрешите доступ к микрофону и распознаванию речи."

        transcriptView.translatesAutoresizingMaskIntoConstraints = false
        transcriptView.font = .preferredFont(forTextStyle: .body)
        transcriptView.isEditable = false
        transcriptView.layer.cornerRadius = 16
        transcriptView.backgroundColor = .secondarySystemBackground
        transcriptView.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        transcriptView.text = "Здесь появится распознанный текст."

        recordButton.translatesAutoresizingMaskIntoConstraints = false
        recordButton.configuration = .filled()
        recordButton.configuration?.cornerStyle = .large
        recordButton.addTarget(self, action: #selector(handleRecordButtonTap), for: .touchUpInside)

        addTextButton.translatesAutoresizingMaskIntoConstraints = false
        addTextButton.configuration = .tinted()
        addTextButton.configuration?.cornerStyle = .large
        addTextButton.configuration?.title = "Добавить текстом"
        addTextButton.addTarget(self, action: #selector(handleAddTextButtonTap), for: .touchUpInside)

        notesTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        notesTitleLabel.font = .preferredFont(forTextStyle: .title3)
        notesTitleLabel.text = "Все записи"

        sortButton.translatesAutoresizingMaskIntoConstraints = false
        sortButton.configuration = makeSortButtonConfiguration(isCompletedActions: false)
        sortButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        sortButton.showsMenuAsPrimaryAction = true

        selectionDeleteButton.translatesAutoresizingMaskIntoConstraints = false
        selectionDeleteButton.clipsToBounds = true
        selectionDeleteButton.layer.cornerCurve = .continuous
        selectionDeleteButton.layer.cornerRadius = 21
        selectionDeleteButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        selectionDeleteButton.addTarget(self, action: #selector(handleSelectionDeleteTap), for: .touchUpInside)

        selectionDeleteGlassView.translatesAutoresizingMaskIntoConstraints = false
        selectionDeleteGlassView.isUserInteractionEnabled = false
        selectionDeleteGlassView.clipsToBounds = true
        selectionDeleteGlassView.layer.cornerCurve = .continuous
        selectionDeleteGlassView.layer.cornerRadius = 21
        if #available(iOS 26.0, *) {
            selectionDeleteGlassView.effect = UIGlassEffect(style: .clear)
        } else {
            selectionDeleteGlassView.effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
            selectionDeleteGlassView.contentView.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.78)
            selectionDeleteGlassView.layer.borderColor = UIColor.systemRed.withAlphaComponent(0.22).cgColor
            selectionDeleteGlassView.layer.borderWidth = 0.9
        }

        selectionDeleteTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        selectionDeleteTitleLabel.text = "Удалить"
        selectionDeleteTitleLabel.textColor = .systemRed
        selectionDeleteTitleLabel.font = .preferredFont(forTextStyle: .body)
        selectionDeleteTitleLabel.textAlignment = .center
        selectionDeleteTitleLabel.numberOfLines = 1
        selectionDeleteTitleLabel.adjustsFontForContentSizeCategory = true
        selectionDeleteGlassView.contentView.addSubview(selectionDeleteTitleLabel)
        selectionDeleteButton.addSubview(selectionDeleteGlassView)

        selectionMenuButton.translatesAutoresizingMaskIntoConstraints = false
        selectionMenuButton.configuration = makeSelectionMenuConfiguration()
        selectionMenuButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        selectionMenuButton.showsMenuAsPrimaryAction = true

        browsingActionsStackView.translatesAutoresizingMaskIntoConstraints = false
        browsingActionsStackView.axis = .horizontal
        browsingActionsStackView.alignment = .center
        browsingActionsStackView.spacing = 8
        browsingActionsStackView.layer.zPosition = 20
        browsingActionsStackView.setContentCompressionResistancePriority(.required, for: .horizontal)
        browsingActionsStackView.addArrangedSubview(sortButton)

        selectionActionsStackView.translatesAutoresizingMaskIntoConstraints = false
        selectionActionsStackView.axis = .horizontal
        selectionActionsStackView.alignment = .center
        selectionActionsStackView.spacing = 8
        selectionActionsStackView.setContentCompressionResistancePriority(.required, for: .horizontal)
        selectionActionsStackView.addArrangedSubview(selectionDeleteButton)
        selectionActionsStackView.addArrangedSubview(selectionMenuButton)
        selectionActionsStackView.isHidden = true
        selectionActionsStackView.alpha = 0
        selectionActionsStackView.transform = CGAffineTransform(translationX: 0, y: -6)

        filterScrollView.translatesAutoresizingMaskIntoConstraints = false
        filterScrollView.showsHorizontalScrollIndicator = false

        filterSelectionBubble.translatesAutoresizingMaskIntoConstraints = false
        if #available(iOS 26.0, *) {
            let glassEffect = UIGlassEffect(style: .clear)
            glassEffect.tintColor = UIColor.white.withAlphaComponent(0.14)
            glassEffect.isInteractive = true
            filterSelectionBubble.effect = glassEffect
        } else {
            filterSelectionBubble.effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
        }
        filterSelectionBubble.layer.cornerRadius = 18
        filterSelectionBubble.layer.cornerCurve = .continuous
        filterSelectionBubble.clipsToBounds = true
        if #unavailable(iOS 26.0) {
            filterSelectionBubble.layer.borderWidth = 0.8
            filterSelectionBubble.layer.borderColor = UIColor.white.withAlphaComponent(0.16).cgColor
            filterSelectionBubble.backgroundColor = .clear
            filterSelectionBubble.contentView.backgroundColor = UIColor.white.withAlphaComponent(0.05)
        } else {
            filterSelectionBubble.layer.borderWidth = 0
            filterSelectionBubble.layer.borderColor = UIColor.clear.cgColor
            filterSelectionBubble.backgroundColor = .clear
            filterSelectionBubble.contentView.backgroundColor = .clear
        }

        filterStackView.translatesAutoresizingMaskIntoConstraints = false
        filterStackView.axis = .horizontal
        filterStackView.spacing = 8
        filterScrollView.addSubview(filterSelectionBubble)
        filterScrollView.addSubview(filterStackView)

        tableView.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.text = "Пока нет сохраненных записей."
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.font = .preferredFont(forTextStyle: .body)
        emptyLabel.textAlignment = .center

        configureFloatingButtons()

        view.addSubview(filterScrollView)
        view.addSubview(notesTitleLabel)
        view.addSubview(browsingActionsStackView)
        view.addSubview(selectionActionsStackView)
        view.addSubview(tableView)
        view.addSubview(emptyLabel)
        view.addSubview(floatingTextButton)
        view.addSubview(floatingVoiceButton)
        view.addSubview(floatingMainButton)
        view.bringSubviewToFront(notesTitleLabel)
        view.bringSubviewToFront(browsingActionsStackView)
        view.bringSubviewToFront(selectionActionsStackView)

        NSLayoutConstraint.activate([
            selectionDeleteButton.heightAnchor.constraint(equalToConstant: 42),
            selectionDeleteButton.widthAnchor.constraint(equalToConstant: 108),
            selectionDeleteGlassView.topAnchor.constraint(equalTo: selectionDeleteButton.topAnchor),
            selectionDeleteGlassView.bottomAnchor.constraint(equalTo: selectionDeleteButton.bottomAnchor),
            selectionDeleteGlassView.leadingAnchor.constraint(equalTo: selectionDeleteButton.leadingAnchor),
            selectionDeleteGlassView.trailingAnchor.constraint(equalTo: selectionDeleteButton.trailingAnchor),
            selectionDeleteTitleLabel.topAnchor.constraint(equalTo: selectionDeleteGlassView.contentView.topAnchor, constant: 8),
            selectionDeleteTitleLabel.bottomAnchor.constraint(equalTo: selectionDeleteGlassView.contentView.bottomAnchor, constant: -8),
            selectionDeleteTitleLabel.leadingAnchor.constraint(equalTo: selectionDeleteGlassView.contentView.leadingAnchor, constant: 12),
            selectionDeleteTitleLabel.trailingAnchor.constraint(equalTo: selectionDeleteGlassView.contentView.trailingAnchor, constant: -12),

            filterScrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            filterScrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            filterScrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            filterScrollView.heightAnchor.constraint(equalToConstant: 36),

            filterSelectionBubble.topAnchor.constraint(equalTo: filterScrollView.frameLayoutGuide.topAnchor),
            filterSelectionBubble.bottomAnchor.constraint(equalTo: filterScrollView.frameLayoutGuide.bottomAnchor),

            filterStackView.topAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.topAnchor),
            filterStackView.bottomAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.bottomAnchor),
            filterStackView.leadingAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.leadingAnchor, constant: 16),
            filterStackView.trailingAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.trailingAnchor, constant: -16),
            filterStackView.heightAnchor.constraint(equalTo: filterScrollView.frameLayoutGuide.heightAnchor),

            notesTitleLabel.topAnchor.constraint(equalTo: filterScrollView.bottomAnchor, constant: 6),
            notesTitleLabel.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),

            selectionActionsStackView.centerYAnchor.constraint(equalTo: notesTitleLabel.centerYAnchor, constant: 8),
            selectionActionsStackView.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),

            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: tableView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),
            
            floatingMainButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
            floatingMainButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20),
            floatingMainButton.widthAnchor.constraint(equalToConstant: 58),
            floatingMainButton.heightAnchor.constraint(equalToConstant: 58),

            floatingVoiceButton.trailingAnchor.constraint(equalTo: floatingMainButton.trailingAnchor),
            floatingVoiceButton.bottomAnchor.constraint(equalTo: floatingMainButton.topAnchor, constant: -12),
            floatingVoiceButton.widthAnchor.constraint(equalToConstant: 180),
            floatingVoiceButton.heightAnchor.constraint(equalToConstant: 44),

            floatingTextButton.trailingAnchor.constraint(equalTo: floatingMainButton.trailingAnchor),
            floatingTextButton.bottomAnchor.constraint(equalTo: floatingVoiceButton.topAnchor, constant: -10),
            floatingTextButton.widthAnchor.constraint(equalToConstant: 180),
            floatingTextButton.heightAnchor.constraint(equalToConstant: 44)
        ])

        filterSelectionLeadingConstraint = filterSelectionBubble.leadingAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.leadingAnchor, constant: 16)
        filterSelectionWidthConstraint = filterSelectionBubble.widthAnchor.constraint(equalToConstant: 56)
        notesTitleTrailingToBrowsingConstraint = notesTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: browsingActionsStackView.leadingAnchor, constant: -12)
        browsingActionsCenterYConstraint = browsingActionsStackView.centerYAnchor.constraint(equalTo: notesTitleLabel.centerYAnchor, constant: 6)
        browsingActionsTopConstraint = browsingActionsStackView.topAnchor.constraint(equalTo: notesTitleLabel.bottomAnchor, constant: 5)
        browsingActionsLeadingConstraint = browsingActionsStackView.leadingAnchor.constraint(equalTo: notesTitleLabel.leadingAnchor)
        browsingActionsTrailingConstraint = browsingActionsStackView.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor)
        tableTopConstraint = tableView.topAnchor.constraint(equalTo: notesTitleLabel.bottomAnchor, constant: 8)
        filterSelectionLeadingConstraint?.isActive = true
        filterSelectionWidthConstraint?.isActive = true
        notesTitleTrailingToBrowsingConstraint?.isActive = true
        browsingActionsCenterYConstraint?.isActive = true
        browsingActionsTrailingConstraint?.isActive = true
        tableTopConstraint?.isActive = true
    }

    private func configureFloatingButtons() {
        floatingMainButton.translatesAutoresizingMaskIntoConstraints = false
        floatingVoiceButton.translatesAutoresizingMaskIntoConstraints = false
        floatingTextButton.translatesAutoresizingMaskIntoConstraints = false

        floatingMainButton.configuration = makeMainGlassConfiguration()
        floatingMainButton.addTarget(self, action: #selector(handleFloatingMainTap), for: .touchUpInside)

        floatingVoiceButton.configuration = makeGlassLikeConfiguration(
            title: "Добавить голосом",
            imageName: "mic.fill"
        )
        floatingVoiceButton.addTarget(self, action: #selector(handleFloatingVoiceTap), for: .touchUpInside)

        floatingTextButton.configuration = makeGlassLikeConfiguration(
            title: "Добавить текстом",
            imageName: "text.badge.plus"
        )
        floatingTextButton.addTarget(self, action: #selector(handleFloatingTextTap), for: .touchUpInside)

        setFloatingMenu(expanded: false, animated: false)
    }

    private func prepareFeedbackGenerators() {
        selectionFeedback.prepare()
        softImpactFeedback.prepare()
        lightImpactFeedback.prepare()
        rigidImpactFeedback.prepare()
        successFeedback.prepare()
    }

    private func makeGlassLikeConfiguration(title: String?, imageName: String) -> UIButton.Configuration {
        let configuration: UIButton.Configuration
        if #available(iOS 26.0, *) {
            configuration = .glass()
        } else {
            configuration = .plain()
        }

        var updatedConfiguration = configuration
        updatedConfiguration.title = title
        updatedConfiguration.image = UIImage(systemName: imageName)
        updatedConfiguration.imagePadding = title == nil ? 0 : 8
        updatedConfiguration.cornerStyle = .capsule

        if #unavailable(iOS 26.0) {
            updatedConfiguration.baseBackgroundColor = UIColor.systemBackground.withAlphaComponent(0.78)
            updatedConfiguration.baseForegroundColor = .label
            updatedConfiguration.background.strokeColor = UIColor.white.withAlphaComponent(0.22)
            updatedConfiguration.background.strokeWidth = 1
            updatedConfiguration.background.visualEffect = UIBlurEffect(style: .systemUltraThinMaterialDark)
        }

        return updatedConfiguration
    }

    private func makeMainGlassConfiguration() -> UIButton.Configuration {
        let configuration: UIButton.Configuration
        if #available(iOS 26.0, *) {
            configuration = .prominentClearGlass()
        } else {
            configuration = .plain()
        }

        var updatedConfiguration = configuration
        updatedConfiguration.image = UIImage(systemName: "plus")
        updatedConfiguration.cornerStyle = .capsule
        updatedConfiguration.baseForegroundColor = UIColor.systemBlue.withAlphaComponent(0.95)

        if #available(iOS 26.0, *) {
            updatedConfiguration.baseBackgroundColor = UIColor.systemBlue.withAlphaComponent(0.08)
            updatedConfiguration.background.strokeColor = UIColor.systemBlue.withAlphaComponent(0.22)
            updatedConfiguration.background.strokeWidth = 0.8
        } else {
            updatedConfiguration.baseBackgroundColor = UIColor.systemBlue.withAlphaComponent(0.04)
            updatedConfiguration.baseForegroundColor = UIColor.systemBlue.withAlphaComponent(0.95)
            updatedConfiguration.background.strokeColor = UIColor.systemBlue.withAlphaComponent(0.2)
            updatedConfiguration.background.strokeWidth = 0.8
            updatedConfiguration.background.visualEffect = nil
        }

        return updatedConfiguration
    }

    private func makeClearCompletedButtonConfiguration() -> UIButton.Configuration {
        let configuration: UIButton.Configuration
        if #available(iOS 26.0, *) {
            configuration = .clearGlass()
        } else {
            configuration = .plain()
        }

        var updatedConfiguration = configuration
        updatedConfiguration.title = "Очистить"
        updatedConfiguration.cornerStyle = .capsule
        updatedConfiguration.baseForegroundColor = .systemRed
        updatedConfiguration.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)

        if #unavailable(iOS 26.0) {
            updatedConfiguration.baseBackgroundColor = UIColor.systemBackground.withAlphaComponent(0.78)
            updatedConfiguration.background.strokeColor = UIColor.systemRed.withAlphaComponent(0.22)
            updatedConfiguration.background.strokeWidth = 0.9
            updatedConfiguration.background.visualEffect = UIBlurEffect(style: .systemUltraThinMaterialDark)
        }

        return updatedConfiguration
    }

    private func makeSelectionActionConfiguration(title: String, foregroundColor: UIColor) -> UIButton.Configuration {
        let configuration: UIButton.Configuration
        if #available(iOS 26.0, *) {
            configuration = .clearGlass()
        } else {
            configuration = .plain()
        }

        var updatedConfiguration = configuration
        updatedConfiguration.title = title
        updatedConfiguration.cornerStyle = .capsule
        updatedConfiguration.baseForegroundColor = foregroundColor
        updatedConfiguration.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)

        if #unavailable(iOS 26.0) {
            updatedConfiguration.baseBackgroundColor = UIColor.systemBackground.withAlphaComponent(0.78)
            updatedConfiguration.background.strokeColor = foregroundColor.withAlphaComponent(0.22)
            updatedConfiguration.background.strokeWidth = 0.9
            updatedConfiguration.background.visualEffect = UIBlurEffect(style: .systemUltraThinMaterialDark)
        }

        return updatedConfiguration
    }

    private func makeSelectionMenuConfiguration() -> UIButton.Configuration {
        let configuration: UIButton.Configuration
        if #available(iOS 26.0, *) {
            configuration = .clearGlass()
        } else {
            configuration = .plain()
        }

        var updatedConfiguration = configuration
        updatedConfiguration.image = UIImage(systemName: "ellipsis")
        updatedConfiguration.baseForegroundColor = .label
        updatedConfiguration.cornerStyle = .capsule
        updatedConfiguration.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)

        if #unavailable(iOS 26.0) {
            updatedConfiguration.baseBackgroundColor = UIColor.systemBackground.withAlphaComponent(0.78)
            updatedConfiguration.background.strokeColor = UIColor.white.withAlphaComponent(0.16)
            updatedConfiguration.background.strokeWidth = 0.9
            updatedConfiguration.background.visualEffect = UIBlurEffect(style: .systemUltraThinMaterialDark)
        }

        return updatedConfiguration
    }

    private func makeSortButtonConfiguration(isCompletedActions: Bool) -> UIButton.Configuration {
        let configuration: UIButton.Configuration
        if #available(iOS 26.0, *) {
            configuration = .clearGlass()
        } else {
            configuration = .plain()
        }

        var updatedConfiguration = configuration
        updatedConfiguration.image = isCompletedActions ? makeSortActionsImage() : UIImage(systemName: "arrow.up.arrow.down")
        updatedConfiguration.baseForegroundColor = .label
        updatedConfiguration.cornerStyle = .capsule
        updatedConfiguration.contentInsets = isCompletedActions
            ? NSDirectionalEdgeInsets(top: 3, leading: 7, bottom: 3, trailing: 7)
            : NSDirectionalEdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)
        updatedConfiguration.buttonSize = isCompletedActions ? .mini : .medium

        if #unavailable(iOS 26.0) {
            updatedConfiguration.baseBackgroundColor = UIColor.systemBackground.withAlphaComponent(0.78)
            updatedConfiguration.background.strokeColor = UIColor.white.withAlphaComponent(0.16)
            updatedConfiguration.background.strokeWidth = 0.9
            updatedConfiguration.background.visualEffect = UIBlurEffect(style: .systemUltraThinMaterialDark)
        }

        return updatedConfiguration
    }

    private func makeSortActionsImage() -> UIImage? {
        let pointSize: CGFloat = 8
        let trashConfig = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        let sortConfig = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)

        guard
            let trashImage = UIImage(systemName: "trash", withConfiguration: trashConfig),
            let sortImage = UIImage(systemName: "arrow.up.arrow.down", withConfiguration: sortConfig)
        else {
            return UIImage(systemName: "ellipsis")
        }

        let spacing: CGFloat = 2
        let dividerWidth: CGFloat = 1
        let sidePadding: CGFloat = 0
        let imageHeight = max(trashImage.size.height, sortImage.size.height)
        let canvasSize = CGSize(
            width: trashImage.size.width + sortImage.size.width + spacing * 2 + dividerWidth + sidePadding * 2,
            height: imageHeight
        )

        let renderer = UIGraphicsImageRenderer(size: canvasSize)
        let image = renderer.image { context in
            let dividerRect = CGRect(
                x: sidePadding + trashImage.size.width + spacing,
                y: 1,
                width: dividerWidth,
                height: canvasSize.height - 2
            )
            UIColor.white.withAlphaComponent(0.32).setFill()
            context.fill(dividerRect)

            let trashOrigin = CGPoint(
                x: sidePadding,
                y: (canvasSize.height - trashImage.size.height) / 2
            )
            let sortOrigin = CGPoint(
                x: dividerRect.maxX + spacing,
                y: (canvasSize.height - sortImage.size.height) / 2
            )

            trashImage.draw(at: trashOrigin)
            sortImage.draw(at: sortOrigin)
        }

        return image.withRenderingMode(.alwaysTemplate)
    }

    private func setFloatingMenu(expanded: Bool, animated: Bool) {
        isFloatingMenuExpanded = expanded
        let changes = {
            self.floatingVoiceButton.alpha = expanded ? 1 : 0
            self.floatingTextButton.alpha = expanded ? 1 : 0
            self.floatingVoiceButton.transform = expanded ? .identity : CGAffineTransform(translationX: 0, y: 10)
            self.floatingTextButton.transform = expanded ? .identity : CGAffineTransform(translationX: 0, y: 10)
            self.floatingMainButton.transform = expanded ? CGAffineTransform(rotationAngle: .pi / 4) : .identity
        }

        floatingVoiceButton.isUserInteractionEnabled = expanded
        floatingTextButton.isUserInteractionEnabled = expanded

        if animated {
            UIView.animate(withDuration: 0.2, animations: changes)
        } else {
            changes()
        }
    }

    private func configureTableView() {
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "VoiceCell")
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 72
        tableView.addGestureRecognizer(deleteSelectionGestureRecognizer)
    }

    private func configureFilters() {
        filterStackView.arrangedSubviews.forEach { view in
            filterStackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        let allButton = makeFilterButton(title: "Все", kind: nil)
        filterStackView.addArrangedSubview(allButton)

        let completedButton = makeFilterButton(title: "Выполнено", kind: nil)
        completedButton.tag = completedFilterTag
        filterStackView.addArrangedSubview(completedButton)

        for kind in VoiceEntryKind.allCases {
            filterStackView.addArrangedSubview(makeFilterButton(title: kind.title, kind: kind))
        }

        updateFilterButtons(animated: false)
    }

    private func makeFilterButton(title: String, kind: VoiceEntryKind?) -> UIButton {
        let button = UIButton(type: .system)
        button.configuration = .plain()
        button.configuration?.title = title
        button.configuration?.cornerStyle = .capsule
        button.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)
        button.sizeToFit()
        button.tag = kindTag(for: kind)
        button.addTarget(self, action: #selector(handleFilterButtonTap(_:)), for: .touchUpInside)
        return button
    }

    private func kindTag(for kind: VoiceEntryKind?) -> Int {
        guard let kind else {
            return allFilterTag
        }

        return VoiceEntryKind.allCases.firstIndex(of: kind) ?? -1
    }

    private func kindForTag(_ tag: Int) -> VoiceEntryKind? {
        guard tag >= 0, tag < VoiceEntryKind.allCases.count else {
            return nil
        }

        return VoiceEntryKind.allCases[tag]
    }

    private func updateFilterButtons(animated: Bool = true) {
        for case let button as UIButton in filterStackView.arrangedSubviews {
            let kind = kindForTag(button.tag)
            let isSelected: Bool
            if button.tag == completedFilterTag {
                isSelected = isCompletedFilterSelected
            } else if button.tag == allFilterTag {
                isSelected = selectedFilter == nil && !isCompletedFilterSelected
            } else {
                isSelected = kind == selectedFilter && !isCompletedFilterSelected
            }
            button.configuration?.baseBackgroundColor = .clear
            button.configuration?.baseForegroundColor = filterTextColor(for: kind, tag: button.tag, isSelected: isSelected)
            button.alpha = isSelected ? 1 : 0.9
        }

        updateFilterSelectionBubble(animated: animated)
    }

    private func filterTextColor(for kind: VoiceEntryKind?, tag: Int, isSelected: Bool) -> UIColor {
        if isSelected {
            return .white
        }

        if tag == completedFilterTag {
            return UIColor(red: 0.38, green: 0.78, blue: 0.56, alpha: 0.96)
        }

        if kind == .reminder {
            return UIColor(red: 0.88, green: 0.74, blue: 0.22, alpha: 0.96)
        }

        if kind == .password {
            return UIColor(red: 0.38, green: 0.62, blue: 0.96, alpha: 0.96)
        }

        return .secondaryLabel
    }

    private func updateFilterSelectionBubble(animated: Bool) {
        guard let selectedButton = selectedFilterButton() else {
            filterSelectionBubble.isHidden = true
            return
        }

        filterSelectionBubble.isHidden = false
        let buttonFrame = filterScrollView.convert(selectedButton.frame, from: selectedButton.superview)
        filterSelectionLeadingConstraint?.constant = buttonFrame.minX
        filterSelectionWidthConstraint?.constant = buttonFrame.width

        let layoutChanges = {
            self.filterScrollView.layoutIfNeeded()
        }

        if animated {
            let direction: CGFloat = buttonFrame.midX >= filterSelectionBubble.frame.midX ? 1 : -1
            let travelDistance = abs(filterSelectionBubble.frame.midX - buttonFrame.midX)
            let stretchScale = min(1.12, 1 + travelDistance / 760)
            filterSelectionBubble.transform = CGAffineTransform(scaleX: 0.97, y: 0.93)

            UIView.animateKeyframes(
                withDuration: 0.42,
                delay: 0,
                options: [.beginFromCurrentState, .calculationModeCubic],
                animations: {
                    UIView.addKeyframe(withRelativeStartTime: 0, relativeDuration: 0.6) {
                        self.filterSelectionBubble.transform = CGAffineTransform(translationX: direction * 5, y: -0.8).scaledBy(x: stretchScale, y: 0.94)
                        layoutChanges()
                    }

                    UIView.addKeyframe(withRelativeStartTime: 0.6, relativeDuration: 0.25) {
                        self.filterSelectionBubble.transform = CGAffineTransform(translationX: direction * -1.5, y: 0.15).scaledBy(x: 0.985, y: 1.03)
                    }

                    UIView.addKeyframe(withRelativeStartTime: 0.85, relativeDuration: 0.15) {
                        self.filterSelectionBubble.transform = .identity
                    }
                }
            )
        } else {
            filterSelectionBubble.transform = .identity
            layoutChanges()
        }

        centerFilterButton(selectedButton, animated: animated)
    }

    private func selectedFilterButton() -> UIButton? {
        let selectedTag = isCompletedFilterSelected ? completedFilterTag : kindTag(for: selectedFilter)
        return filterStackView.arrangedSubviews
            .compactMap { $0 as? UIButton }
            .first(where: { $0.tag == selectedTag })
    }

    private func centerFilterButton(_ button: UIButton, animated: Bool) {
        let buttonFrame = filterScrollView.convert(button.frame, from: button.superview)
        let visibleWidth = filterScrollView.bounds.width
        let contentWidth = filterScrollView.contentSize.width
        guard visibleWidth > 0, contentWidth > visibleWidth else {
            return
        }

        let targetOffsetX = max(0, min(buttonFrame.midX - visibleWidth / 2, contentWidth - visibleWidth))
        let targetOffset = CGPoint(x: targetOffsetX, y: 0)

        guard animated else {
            filterScrollView.contentOffset = targetOffset
            return
        }

        UIView.animate(
            withDuration: 0.34,
            delay: 0,
            usingSpringWithDamping: 0.9,
            initialSpringVelocity: 0.12,
            options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseInOut]
        ) {
            self.filterScrollView.contentOffset = targetOffset
        }
    }

    private func updateNotesTitle(animatedActions: Bool = false) {
        if isCompletedFilterSelected {
            notesTitleLabel.text = "Выполнено"
        } else if let selectedFilter {
            notesTitleLabel.text = selectedFilter.title
        } else {
            notesTitleLabel.text = "Все записи"
        }

        selectionMenuButton.menu = makeSelectionMenu()
        setSelectionActionsVisible(isSelectionModeActive, animated: animatedActions)
        updateBrowsingActionsLayout(animated: animatedActions)
    }

    private func setSelectionActionsVisible(_ visible: Bool, animated: Bool) {
        let currentlyVisible = !selectionActionsStackView.isHidden && selectionActionsStackView.alpha > 0.01
        guard visible != currentlyVisible else {
            if visible {
                view.bringSubviewToFront(selectionActionsStackView)
            }
            return
        }

        let shouldAnimate = animated || view.window != nil
        if visible {
            selectionActionsStackView.isHidden = false
            view.bringSubviewToFront(selectionActionsStackView)
            view.layoutIfNeeded()
            let sourceTransform = selectionActionsTransformFromSortButton(scale: 0.58)
            selectionActionsStackView.alpha = 0
            selectionActionsStackView.transform = sourceTransform

            guard shouldAnimate else {
                selectionActionsStackView.alpha = 1
                selectionActionsStackView.transform = .identity
                return
            }

            UIView.animate(
                withDuration: 0.38,
                delay: 0,
                options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseInOut]
            ) {
                self.selectionActionsStackView.alpha = 1
                self.selectionActionsStackView.transform = .identity
            }
        } else {
            let sourceTransform = selectionActionsTransformFromSortButton(scale: 0.58)
            guard shouldAnimate else {
                selectionActionsStackView.alpha = 0
                selectionActionsStackView.transform = sourceTransform
                selectionActionsStackView.isHidden = true
                return
            }

            UIView.animate(
                withDuration: 0.28,
                delay: 0,
                options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseInOut]
            ) {
                self.selectionActionsStackView.alpha = 0
                self.selectionActionsStackView.transform = sourceTransform
            } completion: { _ in
                if !self.isSelectionModeActive {
                    self.selectionActionsStackView.isHidden = true
                    self.selectionActionsStackView.transform = sourceTransform
                }
            }
        }
    }

    private func selectionActionsTransformFromSortButton(scale: CGFloat) -> CGAffineTransform {
        view.layoutIfNeeded()
        selectionActionsStackView.layoutIfNeeded()
        let sortCenter = sortButton.convert(
            CGPoint(x: sortButton.bounds.midX, y: sortButton.bounds.midY),
            to: view
        )
        let actionsCenter = selectionActionsStackView.convert(
            CGPoint(x: selectionActionsStackView.bounds.midX, y: selectionActionsStackView.bounds.midY),
            to: view
        )
        return CGAffineTransform(
            a: scale,
            b: 0,
            c: 0,
            d: scale,
            tx: sortCenter.x - actionsCenter.x,
            ty: sortCenter.y - actionsCenter.y
        )
    }

    private func updateBrowsingActionsLayout(animated: Bool) {
        let hasSelection = !pendingDeleteEntryIDs.isEmpty
        let shouldShowCompletedActionsLayout = isCompletedFilterSelected && !hasSelection

        browsingActionsStackView.isHidden = hasSelection
        if !browsingActionsStackView.isHidden {
            view.bringSubviewToFront(browsingActionsStackView)
        }

        sortButton.menu = makeSortMenu()
        let applyConfiguration = {
            self.sortButton.configuration = self.makeSortButtonConfiguration(isCompletedActions: self.isCompletedFilterSelected)
        }

        if animated {
            UIView.transition(
                with: sortButton,
                duration: 0.22,
                options: [.transitionCrossDissolve, .beginFromCurrentState]
            ) {
                applyConfiguration()
            }
        } else {
            applyConfiguration()
        }

        notesTitleTrailingToBrowsingConstraint?.isActive = !shouldShowCompletedActionsLayout
        browsingActionsCenterYConstraint?.isActive = !shouldShowCompletedActionsLayout
        browsingActionsTopConstraint?.isActive = shouldShowCompletedActionsLayout
        browsingActionsLeadingConstraint?.isActive = shouldShowCompletedActionsLayout
        browsingActionsTrailingConstraint?.isActive = !shouldShowCompletedActionsLayout
        tableTopConstraint?.constant = shouldShowCompletedActionsLayout ? 30 : 8

        let needsLayoutAnimation = animated && isShowingCompletedActionsLayout != shouldShowCompletedActionsLayout
        isShowingCompletedActionsLayout = shouldShowCompletedActionsLayout

        if needsLayoutAnimation {
            UIView.animate(
                withDuration: 0.34,
                delay: 0,
                usingSpringWithDamping: 0.88,
                initialSpringVelocity: 0.08,
                options: [.beginFromCurrentState, .curveEaseInOut]
            ) {
                self.view.layoutIfNeeded()
            }
        } else {
            view.layoutIfNeeded()
        }
    }

    private func animateEntriesTransitionForFilterChange() {
        UIView.transition(
            with: tableView,
            duration: 0.26,
            options: [.transitionCrossDissolve, .allowAnimatedContent, .beginFromCurrentState]
        ) {
            self.tableView.reloadData()
            self.tableView.layoutIfNeeded()
        }

        let visibleCells = tableView.visibleCells
        for (index, cell) in visibleCells.enumerated() {
            cell.alpha = 0
            cell.transform = CGAffineTransform(translationX: 0, y: 7).scaledBy(x: 0.992, y: 0.992)
            UIView.animate(
                withDuration: 0.46,
                delay: Double(index) * 0.03,
                usingSpringWithDamping: 0.9,
                initialSpringVelocity: 0.06,
                options: [.beginFromCurrentState, .curveEaseOut]
            ) {
                cell.alpha = 1
                cell.transform = .identity
            }
        }
    }

    private func filteredEntries() -> [VoiceEntry] {
        if isCompletedFilterSelected {
            return sortedEntries(entries.filter(\.isCompleted))
        }

        guard let selectedFilter else {
            let activeEntries = sortedEntries(entries.filter { !$0.isCompleted })
            let completedEntries = sortedEntries(entries.filter(\.isCompleted))
            return activeEntries + completedEntries
        }

        return sortedEntries(entries.filter { $0.kind == selectedFilter && !$0.isCompleted })
    }

    private func makeSortMenu() -> UIMenu {
        let byCreated = UIAction(
            title: "По добавлению",
            state: currentSortMode == .createdAscending ? .on : .off
        ) { [weak self] _ in
            self?.applySortMode(.createdAscending)
        }

        let byDeadline = UIAction(
            title: "По сроку",
            state: currentSortMode == .deadlineAscending ? .on : .off
        ) { [weak self] _ in
            self?.applySortMode(.deadlineAscending)
        }

        var children: [UIMenuElement] = [byCreated, byDeadline]
        if isCompletedFilterSelected {
            children.append(
                UIAction(title: "Очистить", attributes: .destructive) { [weak self] _ in
                    self?.handleClearCompletedTap()
                }
            )
        }

        return UIMenu(title: "Сортировать", children: children)
    }

    private func applySortMode(_ mode: EntrySortMode) {
        currentSortMode = mode
        sortButton.menu = makeSortMenu()
        tableView.reloadData()
        updateEmptyState()
    }

    private func sortedEntries(_ entries: [VoiceEntry]) -> [VoiceEntry] {
        switch currentSortMode {
        case .natural:
            return entries
        case .createdAscending:
            return entries.sorted {
                if $0.createdAt == $1.createdAt {
                    return $0.id.uuidString < $1.id.uuidString
                }
                return $0.createdAt > $1.createdAt
            }
        case .deadlineAscending:
            return entries.sorted { lhs, rhs in
                switch (lhs.deadline, rhs.deadline) {
                case let (left?, right?):
                    if left == right {
                        return lhs.createdAt < rhs.createdAt
                    }
                    return left < right
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                case (nil, nil):
                    if lhs.createdAt == rhs.createdAt {
                        return lhs.id.uuidString < rhs.id.uuidString
                    }
                    return lhs.createdAt < rhs.createdAt
                }
            }
        }
    }

    private func updateEntry(_ updatedEntry: VoiceEntry) {
        guard let index = entries.firstIndex(where: { $0.id == updatedEntry.id }) else {
            return
        }

        entries[index] = updatedEntry
        store.save(entries)
        reminderScheduler.updateNotification(for: updatedEntry)
        tableView.reloadData()
        updateEmptyState()
    }

    private func formattedDeadline(_ date: Date?) -> String? {
        guard let date else {
            return nil
        }

        return deadlineFormatter.string(from: date)
    }

    private func effectiveKind(for entry: VoiceEntry) -> VoiceEntryKind {
        if entry.kind == .task || !entry.subtasks.isEmpty {
            return .task
        }

        return entry.kind
    }

    private func secondaryText(for entry: VoiceEntry) -> String {
        let kind = effectiveKind(for: entry)
        var parts = [kind.title]

        if entry.isCompleted {
            parts.append("Выполнено")
        }

        if let deadlineText = formattedDeadline(entry.deadline) {
            if entry.kind == .reminder {
                parts.append(deadlineText)
            } else {
                parts.append("Срок: \(deadlineText)")
            }
        } else {
            parts.append(deadlineFormatter.string(from: entry.createdAt))
        }

        if !entry.subtasks.isEmpty {
            parts.append("Подзадач: \(entry.subtasks.count)")
        }

        return parts.joined(separator: " • ")
    }

    private func deadlinePrompt(for entry: VoiceEntry) -> String {
        entry.kind == .reminder ? "Напомнить в" : "Выполнить до"
    }

    private func requestPermissions() {
        reminderScheduler.requestAuthorization()

        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                self?.speechAuthorized = status == .authorized
                self?.updatePermissionsState()
            }
        }

        if #available(iOS 17.0, *) {
            AVAudioApplication.requestRecordPermission { [weak self] granted in
                DispatchQueue.main.async {
                    self?.microphoneAuthorized = granted
                    self?.updatePermissionsState()
                }
            }
        } else {
            AVAudioSession.sharedInstance().requestRecordPermission { [weak self] granted in
                DispatchQueue.main.async {
                    self?.microphoneAuthorized = granted
                    self?.updatePermissionsState()
                }
            }
        }
    }

    private func updatePermissionsState() {
        if speechAuthorized && microphoneAuthorized {
            statusLabel.text = "Нажмите кнопку и скажите голосовую заметку."
            recordButton.isEnabled = true
            return
        }

        recordButton.isEnabled = false
        if !speechAuthorized && !microphoneAuthorized {
            statusLabel.text = "Нужен доступ к микрофону и распознаванию речи."
        } else if !speechAuthorized {
            statusLabel.text = "Нужен доступ к распознаванию речи."
        } else {
            statusLabel.text = "Нужен доступ к микрофону."
        }
    }

    @objc
    private func handleRecordButtonTap() {
        if isRecording {
            lightImpactFeedback.impactOccurred()
            stopRecording(shouldSave: true)
        } else {
            softImpactFeedback.impactOccurred()
            startRecording()
        }
        prepareFeedbackGenerators()
    }

    @objc
    private func handleFloatingMainTap() {
        lightImpactFeedback.impactOccurred()
        setFloatingMenu(expanded: !isFloatingMenuExpanded, animated: true)
        prepareFeedbackGenerators()
    }

    @objc
    private func handleFloatingVoiceTap() {
        if isRecording {
            lightImpactFeedback.impactOccurred()
            stopRecording(shouldSave: true)
        } else {
            softImpactFeedback.impactOccurred()
            startRecording()
        }
        setFloatingMenu(expanded: false, animated: true)
        prepareFeedbackGenerators()
    }

    @objc
    private func handleFloatingTextTap() {
        lightImpactFeedback.impactOccurred()
        handleAddTextButtonTap()
        setFloatingMenu(expanded: false, animated: true)
        prepareFeedbackGenerators()
    }

    @objc
    private func handleAddTextButtonTap() {
        let isReminderFlow = selectedFilter == .reminder
        let isPasswordFlow = selectedFilter == .password
        let alert = UIAlertController(
            title: isReminderFlow ? "Новое напоминание" : (isPasswordFlow ? "Новый пароль" : "Новая запись"),
            message: isReminderFlow
                ? "Введите текст напоминания."
                : (isPasswordFlow ? "Введите пароль или данные для входа." : "Введите текст, а приложение само определит тип записи."),
            preferredStyle: .alert
        )
        alert.addTextField { textField in
            textField.placeholder = isReminderFlow
                ? "Например: поставить чайник"
                : (isPasswordFlow ? "Введите пароль от:" : "Например: купить молоко завтра утром")
            textField.autocapitalizationType = .sentences
            textField.clearButtonMode = .whileEditing
        }
        if isPasswordFlow {
            alert.addTextField { textField in
                textField.placeholder = "Введите пароль"
                textField.autocapitalizationType = .none
                textField.autocorrectionType = .no
                textField.clearButtonMode = .whileEditing
            }
        }

        let saveAction = UIAlertAction(title: "Сохранить", style: .default) { [weak self, weak alert] _ in
            guard let self, let text = alert?.textFields?.first?.text else {
                return
            }

            if isPasswordFlow {
                let service = text
                let password = alert?.textFields?.dropFirst().first?.text ?? ""
                self.savePasswordEntry(service: service, password: password)
            } else {
                self.saveTextEntry(text)
            }
        }

        alert.addAction(saveAction)
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel))
        present(alert, animated: true)
    }

    @objc
    private func handleAboutButtonTap() {
        let aboutController = AboutViewController()
        let navigationController = UINavigationController(rootViewController: aboutController)
        navigationController.modalPresentationStyle = .fullScreen
        present(navigationController, animated: true)
    }


    @objc
    private func handleFilterButtonTap(_ sender: UIButton) {
        selectionFeedback.selectionChanged()
        if sender.tag == completedFilterTag {
            selectedFilter = nil
            isCompletedFilterSelected = true
        } else {
            selectedFilter = kindForTag(sender.tag)
            isCompletedFilterSelected = false
        }
        updateFilterButtons()
        updateNotesTitle(animatedActions: true)
        updateEmptyState()
        animateEntriesTransitionForFilterChange()
        prepareFeedbackGenerators()
    }

    @objc
    private func handleClearCompletedTap() {
        let alert = UIAlertController(
            title: "Очистить",
            message: "Все выполненные записи будут удалены безвозвратно. Продолжить?",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel))
        alert.addAction(UIAlertAction(title: "Да", style: .destructive) { [weak self] _ in
            guard let self else { return }
            let completedIDs = self.entries.filter(\.isCompleted).map(\.id)
            self.entries.removeAll { $0.isCompleted }
            self.store.save(self.entries)
            completedIDs.forEach { self.reminderScheduler.removeNotification(for: $0) }
            self.tableView.reloadData()
            self.updateEmptyState()
            self.presentDeletionCelebration(
                title: "Выполненные записи",
                subtitle: "Очистка"
            )
        })
        present(alert, animated: true)
    }

    @objc
    private func handleSelectionDeleteTap() {
        resetSelectionActionButtonsVisualState()
        presentDeleteSelectionConfirmation()
    }

    private func makeSelectionMenu() -> UIMenu? {
        guard isSelectionModeActive else {
            return nil
        }

        let selectedEntries = filteredEntries().filter { pendingDeleteEntryIDs.contains($0.id) }
        let canCompleteSelection = !selectedEntries.isEmpty && selectedEntries.contains { !$0.isCompleted }
        let kindActions = VoiceEntryKind.allCases.map { kind in
            UIAction(title: kind.title) { [weak self] _ in
                self?.applySelectionKind(kind)
            }
        }

        let changeKindMenu = UIMenu(title: "Изменить тип", options: .displayInline, children: kindActions)
        var children: [UIMenuElement] = [changeKindMenu]
        if canCompleteSelection {
            let completeAction = UIAction(title: "Готово") { [weak self] _ in
                self?.completeSelectedEntries()
            }
            children.append(completeAction)
        }

        return UIMenu(children: children)
    }

    private func presentCompletionCelebration() {
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.isUserInteractionEnabled = false
        container.alpha = 0
        view.addSubview(container)

        NSLayoutConstraint.activate([
            container.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            container.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -32),
            container.widthAnchor.constraint(equalToConstant: 180),
            container.heightAnchor.constraint(equalToConstant: 180)
        ])

        let blobView = UIVisualEffectView()
        blobView.translatesAutoresizingMaskIntoConstraints = false
        blobView.clipsToBounds = true
        blobView.layer.cornerCurve = .continuous
        blobView.layer.cornerRadius = 28
        blobView.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
        if #available(iOS 26.0, *) {
            let glassEffect = UIGlassEffect(style: .clear)
            glassEffect.tintColor = UIColor.white.withAlphaComponent(0.06)
            blobView.effect = glassEffect
        } else {
            blobView.effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
            blobView.contentView.backgroundColor = UIColor.white.withAlphaComponent(0.03)
            blobView.layer.borderWidth = 0.8
            blobView.layer.borderColor = UIColor.white.withAlphaComponent(0.1).cgColor
        }
        container.addSubview(blobView)

        let blobWidthConstraint = blobView.widthAnchor.constraint(equalToConstant: 118)
        let blobHeightConstraint = blobView.heightAnchor.constraint(equalToConstant: 56)

        let highlightView = UIView()
        highlightView.translatesAutoresizingMaskIntoConstraints = false
        highlightView.isUserInteractionEnabled = false
        highlightView.backgroundColor = UIColor.white.withAlphaComponent(0.18)
        highlightView.layer.cornerCurve = .continuous
        highlightView.layer.cornerRadius = 10
        highlightView.transform = CGAffineTransform(rotationAngle: -0.28)
        blobView.contentView.addSubview(highlightView)

        let checkmarkView = UIImageView(image: UIImage(systemName: "checkmark"))
        checkmarkView.translatesAutoresizingMaskIntoConstraints = false
        checkmarkView.tintColor = UIColor.white.withAlphaComponent(0.96)
        checkmarkView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 31, weight: .semibold)
        checkmarkView.alpha = 0
        checkmarkView.transform = CGAffineTransform(scaleX: 0.78, y: 0.78)
        blobView.contentView.addSubview(checkmarkView)

        let sparkleLeading = UIImageView(image: UIImage(systemName: "sparkles"))
        sparkleLeading.translatesAutoresizingMaskIntoConstraints = false
        sparkleLeading.tintColor = UIColor.white.withAlphaComponent(0.58)
        sparkleLeading.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 12, weight: .regular)
        sparkleLeading.alpha = 0
        container.addSubview(sparkleLeading)

        let sparkleTrailing = UIImageView(image: UIImage(systemName: "sparkles"))
        sparkleTrailing.translatesAutoresizingMaskIntoConstraints = false
        sparkleTrailing.tintColor = UIColor.white.withAlphaComponent(0.46)
        sparkleTrailing.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 10, weight: .regular)
        sparkleTrailing.alpha = 0
        container.addSubview(sparkleTrailing)

        NSLayoutConstraint.activate([
            blobView.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            blobView.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            blobWidthConstraint,
            blobHeightConstraint,

            highlightView.leadingAnchor.constraint(equalTo: blobView.contentView.leadingAnchor, constant: 16),
            highlightView.topAnchor.constraint(equalTo: blobView.contentView.topAnchor, constant: 10),
            highlightView.widthAnchor.constraint(equalToConstant: 44),
            highlightView.heightAnchor.constraint(equalToConstant: 14),

            checkmarkView.centerXAnchor.constraint(equalTo: blobView.contentView.centerXAnchor),
            checkmarkView.centerYAnchor.constraint(equalTo: blobView.contentView.centerYAnchor),

            sparkleLeading.centerXAnchor.constraint(equalTo: blobView.leadingAnchor, constant: -8),
            sparkleLeading.centerYAnchor.constraint(equalTo: blobView.topAnchor, constant: 8),

            sparkleTrailing.centerXAnchor.constraint(equalTo: blobView.trailingAnchor, constant: 8),
            sparkleTrailing.centerYAnchor.constraint(equalTo: blobView.topAnchor, constant: -2)
        ])

        AudioServicesPlaySystemSound(1113)
        successFeedback.notificationOccurred(.success)
        prepareFeedbackGenerators()

        UIView.animate(
            withDuration: 0.42,
            delay: 0,
            usingSpringWithDamping: 0.84,
            initialSpringVelocity: 0.08,
            options: [.beginFromCurrentState, .curveEaseOut]
        ) {
            container.alpha = 1
            blobView.transform = .identity
            blobWidthConstraint.constant = 92
            blobHeightConstraint.constant = 72
            blobView.layer.cornerRadius = 36
            highlightView.alpha = 0.64
            container.layoutIfNeeded()
        }

        UIView.animate(
            withDuration: 0.3,
            delay: 0.18,
            usingSpringWithDamping: 0.9,
            initialSpringVelocity: 0.06,
            options: [.beginFromCurrentState, .curveEaseOut]
        ) {
            blobWidthConstraint.constant = 86
            blobHeightConstraint.constant = 86
            blobView.layer.cornerRadius = 43
            highlightView.transform = CGAffineTransform(rotationAngle: -0.2).scaledBy(x: 0.76, y: 0.82)
            highlightView.alpha = 0.34
            container.layoutIfNeeded()
        }

        UIView.animate(
            withDuration: 0.22,
            delay: 0.26,
            usingSpringWithDamping: 0.92,
            initialSpringVelocity: 0.04,
            options: [.beginFromCurrentState, .curveEaseOut]
        ) {
            checkmarkView.alpha = 1
            checkmarkView.transform = .identity
        }

        UIView.animate(
            withDuration: 0.26,
            delay: 0.34,
            options: [.beginFromCurrentState, .curveEaseOut]
        ) {
            sparkleLeading.alpha = 0.9
            sparkleLeading.transform = CGAffineTransform(translationX: -6, y: -7)
            sparkleTrailing.alpha = 0.8
            sparkleTrailing.transform = CGAffineTransform(translationX: 6, y: -6)
        }

        UIView.animate(
            withDuration: 0.28,
            delay: 0.7,
            options: [.beginFromCurrentState, .curveEaseIn]
        ) {
            container.alpha = 0
            blobView.transform = CGAffineTransform(scaleX: 0.96, y: 0.96).translatedBy(x: 0, y: -5)
            sparkleLeading.alpha = 0
            sparkleTrailing.alpha = 0
            highlightView.alpha = 0.12
        } completion: { _ in
            container.removeFromSuperview()
        }
    }

    private func presentDeletionCelebration(
        title: String,
        subtitle: String? = nil,
        sourceSnapshot: UIView? = nil,
        sourceFrame: CGRect? = nil
    ) {
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.isUserInteractionEnabled = false
        container.alpha = 0
        view.addSubview(container)

        NSLayoutConstraint.activate([
            container.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            container.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -24),
            container.widthAnchor.constraint(equalToConstant: 180),
            container.heightAnchor.constraint(equalToConstant: 180)
        ])

        let blobView = UIVisualEffectView()
        blobView.translatesAutoresizingMaskIntoConstraints = false
        blobView.clipsToBounds = true
        blobView.layer.cornerCurve = .continuous
        blobView.layer.cornerRadius = 43
        blobView.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
        if #available(iOS 26.0, *) {
            let glassEffect = UIGlassEffect(style: .clear)
            glassEffect.tintColor = UIColor.white.withAlphaComponent(0.05)
            blobView.effect = glassEffect
        } else {
            blobView.effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
            blobView.contentView.backgroundColor = UIColor.white.withAlphaComponent(0.03)
            blobView.layer.borderWidth = 0.8
            blobView.layer.borderColor = UIColor.white.withAlphaComponent(0.1).cgColor
        }
        container.addSubview(blobView)

        let blobWidthConstraint = blobView.widthAnchor.constraint(equalToConstant: 86)
        let blobHeightConstraint = blobView.heightAnchor.constraint(equalToConstant: 86)

        let trashIcon = UIView()
        trashIcon.translatesAutoresizingMaskIntoConstraints = false
        trashIcon.alpha = 0
        trashIcon.transform = CGAffineTransform(scaleX: 0.78, y: 0.78)
        blobView.contentView.addSubview(trashIcon)

        let binBody = UIView()
        binBody.translatesAutoresizingMaskIntoConstraints = false
        binBody.layer.cornerCurve = .continuous
        binBody.layer.cornerRadius = 7
        binBody.layer.borderWidth = 2.4
        binBody.layer.borderColor = UIColor.white.withAlphaComponent(0.98).cgColor
        trashIcon.addSubview(binBody)

        let binRim = UIView()
        binRim.translatesAutoresizingMaskIntoConstraints = false
        binRim.backgroundColor = .white
        binRim.layer.cornerRadius = 1.5
        trashIcon.addSubview(binRim)

        let lidView = UIView()
        lidView.translatesAutoresizingMaskIntoConstraints = false
        lidView.backgroundColor = .white
        lidView.layer.cornerRadius = 2
        trashIcon.addSubview(lidView)

        let lidHandle = UIView()
        lidHandle.translatesAutoresizingMaskIntoConstraints = false
        lidHandle.backgroundColor = .white
        lidHandle.layer.cornerRadius = 1
        lidView.addSubview(lidHandle)

        let binLineOne = UIView()
        binLineOne.translatesAutoresizingMaskIntoConstraints = false
        binLineOne.backgroundColor = UIColor.white.withAlphaComponent(0.92)
        binLineOne.layer.cornerRadius = 1
        binBody.addSubview(binLineOne)

        let binLineTwo = UIView()
        binLineTwo.translatesAutoresizingMaskIntoConstraints = false
        binLineTwo.backgroundColor = UIColor.white.withAlphaComponent(0.92)
        binLineTwo.layer.cornerRadius = 1
        binBody.addSubview(binLineTwo)

        NSLayoutConstraint.activate([
            blobView.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            blobView.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            blobWidthConstraint,
            blobHeightConstraint,

            trashIcon.centerXAnchor.constraint(equalTo: blobView.contentView.centerXAnchor),
            trashIcon.centerYAnchor.constraint(equalTo: blobView.contentView.centerYAnchor),
            trashIcon.widthAnchor.constraint(equalToConstant: 52),
            trashIcon.heightAnchor.constraint(equalToConstant: 56),

            binBody.centerXAnchor.constraint(equalTo: trashIcon.centerXAnchor),
            binBody.bottomAnchor.constraint(equalTo: trashIcon.bottomAnchor, constant: -3),
            binBody.widthAnchor.constraint(equalToConstant: 26),
            binBody.heightAnchor.constraint(equalToConstant: 26),

            binRim.centerXAnchor.constraint(equalTo: binBody.centerXAnchor),
            binRim.bottomAnchor.constraint(equalTo: binBody.topAnchor, constant: 3),
            binRim.widthAnchor.constraint(equalToConstant: 32),
            binRim.heightAnchor.constraint(equalToConstant: 3),

            lidView.centerXAnchor.constraint(equalTo: binBody.centerXAnchor),
            lidView.bottomAnchor.constraint(equalTo: binRim.topAnchor, constant: 1),
            lidView.widthAnchor.constraint(equalToConstant: 28),
            lidView.heightAnchor.constraint(equalToConstant: 4),

            lidHandle.centerXAnchor.constraint(equalTo: lidView.centerXAnchor),
            lidHandle.bottomAnchor.constraint(equalTo: lidView.topAnchor, constant: 1),
            lidHandle.widthAnchor.constraint(equalToConstant: 8),
            lidHandle.heightAnchor.constraint(equalToConstant: 2),

            binLineOne.centerXAnchor.constraint(equalTo: binBody.centerXAnchor, constant: -4.5),
            binLineOne.centerYAnchor.constraint(equalTo: binBody.centerYAnchor),
            binLineOne.widthAnchor.constraint(equalToConstant: 2),
            binLineOne.heightAnchor.constraint(equalToConstant: 12),

            binLineTwo.centerXAnchor.constraint(equalTo: binBody.centerXAnchor, constant: 4.5),
            binLineTwo.centerYAnchor.constraint(equalTo: binBody.centerYAnchor),
            binLineTwo.widthAnchor.constraint(equalToConstant: 2),
            binLineTwo.heightAnchor.constraint(equalToConstant: 12)
        ])

        AudioServicesPlaySystemSound(1104)
        rigidImpactFeedback.impactOccurred()
        prepareFeedbackGenerators()

        UIView.animate(
            withDuration: 0.34,
            delay: 0,
            usingSpringWithDamping: 0.88,
            initialSpringVelocity: 0.06,
            options: [.beginFromCurrentState, .curveEaseOut]
        ) {
            container.alpha = 1
            blobView.transform = .identity
            trashIcon.alpha = 1
            trashIcon.transform = .identity
            container.layoutIfNeeded()
        }

        lidView.layer.anchorPoint = CGPoint(x: 0.5, y: 1.0)
        lidView.layer.position = CGPoint(x: 26, y: 22)
        lidView.transform = CGAffineTransform(rotationAngle: -0.5)

        UIView.animateKeyframes(
            withDuration: 0.58,
            delay: 0.18,
            options: [.beginFromCurrentState, .calculationModeCubic]
        ) {
            UIView.addKeyframe(withRelativeStartTime: 0, relativeDuration: 0.22) {
                lidView.transform = CGAffineTransform(rotationAngle: -0.62)
            }
            UIView.addKeyframe(withRelativeStartTime: 0.58, relativeDuration: 0.22) {
                lidView.transform = CGAffineTransform(rotationAngle: 0.08)
            }
            UIView.addKeyframe(withRelativeStartTime: 0.8, relativeDuration: 0.2) {
                lidView.transform = .identity
            }
        }

        UIView.animate(
            withDuration: 0.24,
            delay: 0.84,
            options: [.beginFromCurrentState, .curveEaseIn]
        ) {
            container.alpha = 0
            blobView.transform = CGAffineTransform(scaleX: 0.96, y: 0.96).translatedBy(x: 0, y: -5)
        } completion: { _ in
            container.removeFromSuperview()
        }
    }

    private func applySelectionKind(_ kind: VoiceEntryKind) {
        guard !pendingDeleteEntryIDs.isEmpty else {
            return
        }

        for index in entries.indices where pendingDeleteEntryIDs.contains(entries[index].id) {
            entries[index].kind = kind
            entries[index].isCompleted = false
            reminderScheduler.updateNotification(for: entries[index])
        }

        store.save(entries)
        clearPendingDeleteSelection()
        tableView.reloadData()
        updateEmptyState()
    }

    private func completeSelectedEntries() {
        guard !pendingDeleteEntryIDs.isEmpty else {
            return
        }

        for index in entries.indices where pendingDeleteEntryIDs.contains(entries[index].id) {
            entries[index].isCompleted = true
            reminderScheduler.updateNotification(for: entries[index])
        }

        store.save(entries)
        clearPendingDeleteSelection()
        tableView.reloadData()
        updateEmptyState()
        presentCompletionCelebration()
    }

    private func startRecording() {
        guard speechAuthorized, microphoneAuthorized else {
            updatePermissionsState()
            return
        }

        guard let speechRecognizer, speechRecognizer.isAvailable else {
            showError("Распознавание речи сейчас недоступно.")
            return
        }

        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
        currentTranscript = ""
        transcriptView.text = "Слушаю..."

        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            showError("Не удалось настроить аудио: \(error.localizedDescription)")
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        recognitionRequest = request

        let inputNode = audioEngine.inputNode
        inputNode.removeTap(onBus: 0)

        recognitionTask = speechRecognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }

            if let result {
                self.currentTranscript = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                self.transcriptView.text = self.currentTranscript.isEmpty ? "Слушаю..." : self.currentTranscript
                if result.isFinal && self.isRecording {
                    self.stopRecording(shouldSave: !self.currentTranscript.isEmpty)
                }
                return
            }

            guard let error else {
                return
            }

            let nsError = error as NSError
            if nsError.domain == "kAFAssistantErrorDomain" && nsError.code == 216 {
                return
            }

            self.showError("Ошибка распознавания: \(error.localizedDescription)")
            if self.isRecording {
                self.stopRecording(shouldSave: !self.currentTranscript.isEmpty)
            }
        }

        let recordingFormat = inputNode.inputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
            self?.recognitionRequest?.append(buffer)
        }

        audioEngine.prepare()

        do {
            try audioEngine.start()
            isRecording = true
            statusLabel.text = "Идет запись. Нажмите еще раз, чтобы сохранить."
            updateRecordButton()
        } catch {
            showError("Не удалось начать запись: \(error.localizedDescription)")
        }
    }

    private func stopRecording(shouldSave: Bool) {
        let wasRecording = isRecording
        isRecording = false

        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }

        recognitionRequest?.endAudio()
        recognitionTask?.finish()
        recognitionTask = nil
        recognitionRequest = nil

        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            statusLabel.text = "Запись остановлена, но аудиосессия закрылась с ошибкой."
        }

        if shouldSave {
            saveCurrentTranscript()
        } else if wasRecording {
            statusLabel.text = "Запись остановлена."
        }

        updateRecordButton()
    }

    private func saveCurrentTranscript() {
        saveTextEntry(currentTranscript)
    }

    private func savePasswordEntry(service: String, password: String) {
        let trimmedService = service.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPassword = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedService.isEmpty, !trimmedPassword.isEmpty else {
            statusLabel.text = "Введите, от чего пароль, и сам пароль."
            return
        }

        let formattedPasswordEntry = "\(trimmedService)\n\(trimmedPassword)"
        insertEntry(text: formattedPasswordEntry, kind: .password, deadline: nil)
    }

    private func saveTextEntry(_ text: String) {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else {
            statusLabel.text = "Ничего не распознано. Попробуйте еще раз."
            transcriptView.text = "Здесь появится распознанный текст."
            return
        }

        let correctedText = autocorrectText(trimmedText)
        let kind: VoiceEntryKind
        if selectedFilter == .reminder {
            kind = .reminder
        } else if selectedFilter == .password {
            kind = .password
        } else {
            kind = classify(text: correctedText)
        }
        let deadlineController = TaskDeadlineViewController(
            taskText: correctedText,
            promptTitle: kind == .reminder ? "Когда напомнить" : "Выполнить до",
            allowsSkipping: kind != .reminder
        ) { [weak self] deadline in
            self?.insertEntry(text: correctedText, kind: kind, deadline: deadline)
        }
        let navigationController = UINavigationController(rootViewController: deadlineController)
        navigationController.modalPresentationStyle = .fullScreen
        present(navigationController, animated: true)
    }

    private func insertEntry(text: String, kind: VoiceEntryKind, deadline: Date?) {
        let entry = VoiceEntry(id: UUID(), text: text, kind: kind, createdAt: Date(), deadline: deadline)
        entries.insert(entry, at: 0)
        store.save(entries)
        reminderScheduler.updateNotification(for: entry)
        selectedFilter = nil
        isCompletedFilterSelected = false
        updateFilterButtons()
        updateNotesTitle()
        tableView.reloadData()
        updateEmptyState()

        if kind == .reminder, deadline != nil {
            statusLabel.text = "Напоминание сохранено и уведомление запланировано."
        } else if kind == .task && deadline != nil {
            statusLabel.text = "Задача сохранена со сроком."
        } else {
            statusLabel.text = "Сохранено как: \(kind.title)."
        }
        transcriptView.text = text
    }

    private func classify(text: String) -> VoiceEntryKind {
        let correctedText = autocorrectText(text)
        let normalizedText = correctedText
            .lowercased()
            .replacingOccurrences(of: "ё", with: "е")
            .replacingOccurrences(of: ",", with: " ")
            .replacingOccurrences(of: ".", with: " ")
            .replacingOccurrences(of: ":", with: " ")
            .replacingOccurrences(of: ";", with: " ")
            .replacingOccurrences(of: "!", with: " ")
            .replacingOccurrences(of: "?", with: " ")

        let words = normalizedText
            .split(separator: " ")
            .map(String.init)
            .filter { !$0.isEmpty }

        guard !words.isEmpty else { return .other }

        let hasDigits = normalizedText.contains { $0.isNumber }

        func containsAnyPhrase(_ phrases: [String]) -> Bool {
            phrases.contains { normalizedText.contains($0) }
        }

        func startsWithAny(_ prefixes: [String]) -> Bool {
            prefixes.contains { normalizedText.hasPrefix($0) }
        }

        func containsTokenPrefix(_ prefixes: [String]) -> Bool {
            words.contains { word in
                prefixes.contains { word.hasPrefix($0) }
            }
        }

        func hasVerbLikeWord() -> Bool {
            words.contains { word in
                word.hasSuffix("ть") || word.hasSuffix("ти") || word.hasSuffix("чь")
            }
        }

        let taskPhrases = [
            "нужно", "надо", "сделать", "подготовить", "отправить", "закончить", "выполнить", "задача"
        ]
        let goalPhrases = [
            "цель", "хочу", "добиться", "мечтаю", "планирую", "стремлюсь", "к концу", "за год", "за месяц"
        ]
        let moneyPhrases = ["руб", "рубл", "тысяч", "миллион", "доллар", "$", "€"]
        let eventPhrases = [
            "встреча", "встрет", "созвон", "звонок", "собрание", "мероприятие", "конференция", "вебинар",
            "беседа", "разговор", "общение"
        ]
        let ideaPhrases = [
            "идея", "гипотеза", "концепция", "придумать", "создать", "разработать", "запустить", "проект"
        ]
        let notePhrases = [
            "заметка", "наблюдение", "мысль", "интересно", "заметил", "запись"
        ]
        let timePhrases = [
            "сегодня", "завтра", "утром", "днем", "вечером", "ночью", "в понедельник", "во вторник",
            "в среду", "в четверг", "в пятницу", "в субботу", "в воскресенье", "до "
        ]

        var scores: [VoiceEntryKind: Int] = [.task: 0, .goal: 0, .note: 0, .idea: 0, .event: 0, .reminder: 0, .other: 0]

        if containsAnyPhrase(taskPhrases) { scores[.task, default: 0] += 6 }
        if hasVerbLikeWord() { scores[.task, default: 0] += 2 }
        if containsAnyPhrase(timePhrases) { scores[.task, default: 0] += 2 }
        if startsWithAny(["поесть ", "поспать ", "помыть ", "убраться ", "почитать ", "сделать "]) { scores[.task, default: 0] += 4 }

        if containsAnyPhrase(goalPhrases) { scores[.goal, default: 0] += 7 }
        if hasDigits && containsAnyPhrase(moneyPhrases) { scores[.goal, default: 0] += 6 }
        if containsTokenPrefix(["увелич", "достиг", "заработ", "накоп", "выраст"]) { scores[.goal, default: 0] += 4 }

        if containsAnyPhrase(eventPhrases) { scores[.event, default: 0] += 7 }
        if containsAnyPhrase(["встретиться с", "встретится с", "встреча с", "созвон с", "звонок с"]) {
            scores[.event, default: 0] += 8
        }
        if containsAnyPhrase(["беседа с", "разговор с", "общение с"]) {
            scores[.event, default: 0] += 8
        }
        if hasDigits && containsAnyPhrase(["в ", "к "]) && containsAnyPhrase(timePhrases) { scores[.event, default: 0] += 3 }

        if containsAnyPhrase(ideaPhrases) { scores[.idea, default: 0] += 7 }
        if startsWithAny(["создать ", "придумать ", "разработать ", "собрать ", "запустить "]) { scores[.idea, default: 0] += 5 }
        if containsTokenPrefix(["нов", "улучш", "оптимиз", "автоматиз"]) { scores[.idea, default: 0] += 2 }

        if containsAnyPhrase(notePhrases) { scores[.note, default: 0] += 6 }
        if words.count >= 8 && !hasVerbLikeWord() { scores[.note, default: 0] += 3 }

        if scores[.event, default: 0] > 0 {
            scores[.task, default: 0] -= 1
            scores[.reminder, default: 0] -= 1
        }

        let priority: [VoiceEntryKind] = [.task, .goal, .event, .idea, .note, .other, .reminder]
        let bestKind = priority.max { left, right in
            let leftScore = scores[left, default: 0]
            let rightScore = scores[right, default: 0]
            if leftScore == rightScore {
                return priority.firstIndex(of: left)! > priority.firstIndex(of: right)!
            }
            return leftScore < rightScore
        } ?? .other

        if scores[bestKind, default: 0] <= 0 {
            return words.count >= 5 ? .note : .other
        }

        return bestKind
    }

    private func autocorrectText(_ text: String) -> String {
        let typoMap: [String: String] = [
            "новфй": "новый",
            "ашибка": "ошибка",
            "ашибок": "ошибок",
            "встретится": "встретиться",
            "встретитса": "встретиться",
            "деректор": "директор",
            "декретор": "директор",
            "напаменание": "напоминание",
            "напаминание": "напоминание",
            "пажалуйста": "пожалуйста",
            "напал": "напол",
            "сабака": "собака",
            "сабаку": "собаку",
            "сабаке": "собаке",
            "сабакой": "собакой",
            "собпка": "собака",
            "малако": "молоко",
            "теливизор": "телевизор",
            "званок": "звонок",
            "призинтация": "презентация",
            "калиндарь": "календарь"
        ]

        let normalized = text
            .lowercased()
            .replacingOccurrences(of: "ё", with: "е")

        let tokens = normalized.split(separator: " ").map(String.init)
        let correctedTokens = tokens.map { token in
            let cleaned = token.trimmingCharacters(in: CharacterSet.punctuationCharacters)
            if let direct = typoMap[cleaned] {
                return token.replacingOccurrences(of: cleaned, with: direct)
            }

            if let fuzzy = fuzzyFix(cleaned) {
                return token.replacingOccurrences(of: cleaned, with: fuzzy)
            }

            if let suggested = spellCheckFix(cleaned) {
                return token.replacingOccurrences(of: cleaned, with: suggested)
            }

            return token
        }

        return correctedTokens.joined(separator: " ")
    }

    private func fuzzyFix(_ token: String) -> String? {
        guard token.count >= 4 else { return nil }

        let importantWords = [
            "встретиться", "встреча", "напоминание", "задача", "событие",
            "идея", "цель", "директор", "создать", "разработать", "поесть",
            "собака", "собаку", "собаке", "собакой", "молоко", "телевизор",
            "звонок", "презентация", "календарь", "работа", "магазин",
            "врач", "урок", "встреча", "созвон", "будильник", "чайник",
            "завтрак", "обед", "ужин", "проект", "документ", "сообщение"
        ]

        var bestWord: String?
        var bestDistance = Int.max

        for word in importantWords {
            let distance = levenshteinDistance(token, word)
            if distance < bestDistance {
                bestDistance = distance
                bestWord = word
            }
        }

        guard let bestWord, bestDistance <= 2 else { return nil }
        return bestWord
    }

    private func spellCheckFix(_ token: String) -> String? {
        guard token.count >= 4 else { return nil }

        let checker = UITextChecker()
        let language = "ru_RU"
        let nsRange = NSRange(location: 0, length: token.utf16.count)
        let misspelledRange = checker.rangeOfMisspelledWord(
            in: token,
            range: nsRange,
            startingAt: 0,
            wrap: false,
            language: language
        )

        guard misspelledRange.location != NSNotFound,
              let guesses = checker.guesses(forWordRange: misspelledRange, in: token, language: language),
              let bestGuess = guesses.first,
              !bestGuess.isEmpty else {
            return nil
        }

        return bestGuess.lowercased()
    }

    private func levenshteinDistance(_ lhs: String, _ rhs: String) -> Int {
        let a = Array(lhs)
        let b = Array(rhs)

        guard !a.isEmpty else { return b.count }
        guard !b.isEmpty else { return a.count }

        var prev = Array(0...b.count)
        var curr = Array(repeating: 0, count: b.count + 1)

        for i in 1...a.count {
            curr[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                curr[j] = min(
                    prev[j] + 1,
                    curr[j - 1] + 1,
                    prev[j - 1] + cost
                )
            }
            swap(&prev, &curr)
        }

        return prev[b.count]
    }

    private func updateRecordButton() {
        var configuration = recordButton.configuration ?? .filled()
        configuration.title = isRecording ? "Остановить и сохранить" : "Начать запись"
        configuration.baseBackgroundColor = isRecording ? .systemRed : .systemBlue
        recordButton.configuration = configuration

        var voiceConfiguration = makeGlassLikeConfiguration(
            title: isRecording ? "Остановить и сохранить" : "Добавить голосом",
            imageName: isRecording ? "stop.fill" : "mic.fill"
        )
        if #unavailable(iOS 26.0) {
            voiceConfiguration.baseForegroundColor = isRecording ? .systemRed : .label
        }
        floatingVoiceButton.configuration = voiceConfiguration

        floatingMainButton.configuration = makeMainGlassConfiguration()
    }

    private func updateEmptyState() {
        emptyLabel.isHidden = !filteredEntries().isEmpty
    }

    private func showError(_ message: String) {
        statusLabel.text = message
        updateRecordButton()
    }

    @objc
    private func handleDeleteSelectionLongPress(_ gesture: UILongPressGestureRecognizer) {
        let location = gesture.location(in: tableView)
        let viewLocation = gesture.location(in: view)

        switch gesture.state {
        case .began:
            isSelectionModeActive = true
            pendingDeleteEntryIDs.removeAll()
            pendingDeleteIndexPaths.removeAll()
            pendingDeleteLastTouchedIndexPath = nil
            if let indexPath = tableView.indexPathForRow(at: location) {
                dragSourceIndexPath = indexPath
                dragEntryID = filteredEntries()[indexPath.section].id
                suppressedSelectionTapIndexPath = indexPath
            }
            togglePendingDeleteSelection(at: location)
        case .changed:
            if shouldActivateCategoryDrag(at: viewLocation) || isCategoryDragActive {
                if !isCategoryDragActive {
                    startCategoryDrag(at: viewLocation)
                }
                updateCategoryDrag(at: viewLocation)
            } else if !isCategoryDragActive {
                togglePendingDeleteSelection(at: location)
            }
        case .ended:
            if isCategoryDragActive {
                finishCategoryDrag()
            }
        case .cancelled, .failed:
            clearPendingDeleteSelection()
            cancelCategoryDrag()
        default:
            break
        }
    }

    private func shouldActivateCategoryDrag(at location: CGPoint) -> Bool {
        let frameInView = filterScrollView.convert(filterScrollView.bounds, to: view)
        return frameInView.insetBy(dx: -24, dy: -12).contains(location)
    }

    private func startCategoryDrag(at location: CGPoint) {
        guard let indexPath = dragSourceIndexPath,
              let cell = tableView.cellForRow(at: indexPath) else {
            return
        }

        isCategoryDragActive = true
        let filtered = filteredEntries()
        let selectedIndexPaths = pendingDeleteIndexPaths.sorted()
        let selectedEntryIDs: [UUID] = selectedIndexPaths.compactMap { selectedIndexPath in
            guard selectedIndexPath.section < filtered.count else {
                return nil
            }
            return filtered[selectedIndexPath.section].id
        }
        let snapshotSourceCells: [UITableViewCell] = selectedIndexPaths.compactMap { tableView.cellForRow(at: $0) }

        dragEntryIDs = selectedEntryIDs.isEmpty ? [dragEntryID].compactMap { $0 } : selectedEntryIDs
        clearPendingDeleteSelection()
        beginManualFilterDrag()

        let sourceFrame = view.convert(cell.frame, from: tableView)
        let bubbleWidth = min(sourceFrame.width - 64, 220)
        let bubbleHeight = max(48, min(sourceFrame.height - 10, 54))
        let sourceCells = snapshotSourceCells.isEmpty ? [cell] : snapshotSourceCells
        let snapshotCount = max(1, min(sourceCells.count, 4))
        dragSnapshotViews.removeAll()

        for index in 0..<snapshotCount {
            let sourceCell = sourceCells[index]
            if let glowView = sourceCell.contentView.viewWithTag(9984) {
                glowView.removeFromSuperview()
            }
            sourceCell.setNeedsLayout()
            sourceCell.layoutIfNeeded()
            sourceCell.contentView.setNeedsLayout()
            sourceCell.contentView.layoutIfNeeded()
            let snapshot = sourceCell.snapshotView(afterScreenUpdates: true) ?? UIView(frame: sourceCell.bounds)
            snapshot.frame = CGRect(
                x: sourceFrame.midX - (bubbleWidth / 2),
                y: sourceFrame.midY - (bubbleHeight / 2),
                width: bubbleWidth,
                height: bubbleHeight
            )
            snapshot.layer.cornerRadius = bubbleHeight / 2
            snapshot.layer.cornerCurve = .continuous
            snapshot.clipsToBounds = true
            snapshot.alpha = max(0.18, 0.62 - (CGFloat(index) * 0.16))
            snapshot.layer.shadowColor = UIColor.black.cgColor
            snapshot.layer.shadowOpacity = 0.07
            snapshot.layer.shadowRadius = 10
            snapshot.layer.shadowOffset = CGSize(width: 0, height: 6)
            snapshot.transform = CGAffineTransform(scaleX: 0.96 - (CGFloat(index) * 0.05), y: 0.96 - (CGFloat(index) * 0.05))
            view.addSubview(snapshot)
            dragSnapshotViews.append(snapshot)

            UIView.animate(withDuration: 0.2, delay: Double(index) * 0.045, options: [.curveEaseOut]) {
                snapshot.transform = CGAffineTransform(scaleX: 1.0 - (CGFloat(index) * 0.05), y: 1.0 - (CGFloat(index) * 0.05))
            }
        }

        updateCategoryDrag(at: location)
    }

    private func updateCategoryDrag(
        at location: CGPoint,
        updateSnapshotPosition: Bool = true,
        updateAutoScrollState: Bool = true
    ) {
        guard !dragSnapshotViews.isEmpty else {
            return
        }

        dragLastViewLocation = location
        if updateSnapshotPosition {
            for (index, snapshot) in dragSnapshotViews.enumerated() {
                let offsetX = CGFloat(index) * -18
                let offsetY = CGFloat(index) * 21 - 4
                let targetCenter = CGPoint(x: location.x + offsetX, y: location.y + offsetY)
                UIView.animate(
                    withDuration: 0.1 + (Double(index) * 0.08),
                    delay: 0,
                    options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]
                ) {
                    snapshot.center = targetCenter
                }
            }
        }

        let hoveredButton = hoveredFilterButton(at: location)
        if dragHoveredFilterButton !== hoveredButton {
            setFilterHoverState(for: dragHoveredFilterButton, active: false)
            dragHoveredFilterButton = hoveredButton
            setFilterHoverState(for: hoveredButton, active: true)
            if hoveredButton != nil {
                selectionFeedback.selectionChanged()
                prepareFeedbackGenerators()
            }
        }

        if updateAutoScrollState {
            updateFilterAutoScroll(at: location)
        }
    }

    private func finishCategoryDrag() {
        defer {
            cancelCategoryDrag()
        }

        let entryIDsToMove = dragEntryIDs.isEmpty ? [dragEntryID].compactMap { $0 } : dragEntryIDs
        guard !entryIDsToMove.isEmpty,
              let targetButton = dragHoveredFilterButton else {
            return
        }

        let selectedEntries = entries.filter { entryIDsToMove.contains($0.id) }

        if targetButton.tag == completedFilterTag {
            guard selectedEntries.contains(where: { !$0.isCompleted }) else {
                return
            }
            for index in entries.indices where entryIDsToMove.contains(entries[index].id) {
                entries[index].isCompleted = true
                reminderScheduler.updateNotification(for: entries[index])
            }
        } else if let targetKind = kindForTag(targetButton.tag) {
            for index in entries.indices where entryIDsToMove.contains(entries[index].id) {
                entries[index].kind = targetKind
                entries[index].isCompleted = false
                reminderScheduler.updateNotification(for: entries[index])
            }
        } else {
            return
        }
        store.save(entries)
        tableView.reloadData()
        updateEmptyState()
        if targetButton.tag == completedFilterTag {
            presentCompletionCelebration()
        } else {
            successFeedback.notificationOccurred(.success)
            prepareFeedbackGenerators()
        }
    }

    private func cancelCategoryDrag() {
        stopFilterAutoScroll()
        endManualFilterDrag()
        setFilterHoverState(for: dragHoveredFilterButton, active: false)
        dragHoveredFilterButton = nil
        isCategoryDragActive = false
        dragEntryID = nil
        dragEntryIDs.removeAll()
        dragSourceIndexPath = nil
        dragLastViewLocation = .zero
        for (index, snapshot) in dragSnapshotViews.enumerated() {
            UIView.animate(withDuration: 0.2, delay: Double(index) * 0.045, options: [.curveEaseOut], animations: {
                snapshot.alpha = 0
                snapshot.transform = CGAffineTransform(scaleX: 0.96, y: 0.96)
            }, completion: { _ in
                snapshot.removeFromSuperview()
            })
        }
        dragSnapshotViews.removeAll()
    }

    private func updateFilterAutoScroll(at location: CGPoint) {
        let edgeThreshold: CGFloat = 88
        let screenLeftDistance = location.x - view.bounds.minX
        let screenRightDistance = view.bounds.maxX - location.x

        if screenLeftDistance < edgeThreshold {
            dragAutoScrollDirection = -1
            let proximity = min(1, max(0, (edgeThreshold - screenLeftDistance) / edgeThreshold))
            dragAutoScrollSpeed = 0.45 + pow(proximity, 2.35) * 6.2
        } else if screenRightDistance < edgeThreshold {
            dragAutoScrollDirection = 1
            let proximity = min(1, max(0, (edgeThreshold - screenRightDistance) / edgeThreshold))
            dragAutoScrollSpeed = 0.45 + pow(proximity, 2.35) * 6.2
        } else {
            dragAutoScrollDirection = 0
            dragAutoScrollSpeed = 0
        }

        if dragAutoScrollDirection == 0 {
            stopFilterAutoScroll()
        } else {
            performFilterAutoScrollStep()
            startFilterAutoScrollIfNeeded()
        }
    }

    private func startFilterAutoScrollIfNeeded() {
        guard dragAutoScrollDisplayLink == nil else {
            return
        }

        let displayLink = CADisplayLink(target: self, selector: #selector(handleFilterAutoScrollTick))
        displayLink.add(to: .main, forMode: .common)
        dragAutoScrollDisplayLink = displayLink
    }

    private func stopFilterAutoScroll() {
        dragAutoScrollDisplayLink?.invalidate()
        dragAutoScrollDisplayLink = nil
        dragAutoScrollDirection = 0
        dragAutoScrollSpeed = 0
    }

    @objc
    private func handleFilterAutoScrollTick() {
        guard isCategoryDragActive, dragAutoScrollDirection != 0 else {
            stopFilterAutoScroll()
            return
        }

        performFilterAutoScrollStep()
    }

    private func performFilterAutoScrollStep() {
        filterScrollView.layoutIfNeeded()
        let maxOffsetX = max(0, filterScrollView.contentSize.width - filterScrollView.bounds.width)
        guard maxOffsetX > 0 else {
            stopFilterAutoScroll()
            return
        }

        dragFilterTargetOffset = min(
            max(dragFilterTargetOffset + (dragAutoScrollDirection * dragAutoScrollSpeed), 0),
            maxOffsetX
        )

        let delta = dragFilterTargetOffset - dragFilterVisualOffset
        guard abs(delta) > 0.02 else {
            return
        }

        dragFilterVisualOffset += delta * 0.22
        if abs(dragFilterTargetOffset - dragFilterVisualOffset) < 0.2 {
            dragFilterVisualOffset = dragFilterTargetOffset
        }
        applyManualFilterDragOffset()
        updateCategoryDrag(
            at: dragLastViewLocation,
            updateSnapshotPosition: false,
            updateAutoScrollState: false
        )
    }

    private func beginManualFilterDrag() {
        filterScrollView.layoutIfNeeded()
        dragFilterVisualOffset = filterScrollView.contentOffset.x
        dragFilterTargetOffset = dragFilterVisualOffset
        filterScrollView.setContentOffset(.zero, animated: false)
        applyManualFilterDragOffset(animated: false)
    }

    private func applyManualFilterDragOffset(animated: Bool = true) {
        let translation = CGAffineTransform(translationX: -dragFilterVisualOffset, y: 0)
        let updates = {
            self.filterStackView.transform = translation
            self.filterSelectionBubble.transform = translation
        }

        guard animated else {
            updates()
            return
        }

        UIView.animate(
            withDuration: 0.08,
            delay: 0,
            options: [.beginFromCurrentState, .allowUserInteraction, .curveLinear]
        ) {
            updates()
        }
    }

    private func endManualFilterDrag() {
        guard dragFilterVisualOffset != 0 || filterStackView.transform != .identity || filterSelectionBubble.transform != .identity else {
            return
        }

        filterScrollView.layer.removeAllAnimations()
        filterStackView.layer.removeAllAnimations()
        filterSelectionBubble.layer.removeAllAnimations()
        let finalOffset = dragFilterVisualOffset
        dragFilterVisualOffset = 0
        dragFilterTargetOffset = 0
        filterScrollView.setContentOffset(CGPoint(x: finalOffset, y: 0), animated: false)
        UIView.animate(
            withDuration: 0.22,
            delay: 0,
            usingSpringWithDamping: 0.92,
            initialSpringVelocity: 0.1,
            options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]
        ) {
            self.filterStackView.transform = .identity
            self.filterSelectionBubble.transform = .identity
            self.filterScrollView.layoutIfNeeded()
        }
    }

    private func hoveredFilterButton(at location: CGPoint) -> UIButton? {
        filterStackView.arrangedSubviews
            .compactMap { $0 as? UIButton }
            .first { button in
                let frame = button.convert(button.bounds, to: view).insetBy(dx: -10, dy: -10)
                return frame.contains(location)
            }
    }

    private func setFilterHoverState(for button: UIButton?, active: Bool) {
        guard let button else {
            return
        }

        UIView.animate(withDuration: 0.16) {
            button.transform = active
                ? CGAffineTransform(translationX: 0, y: -1).scaledBy(x: 1.16, y: 1.16)
                : .identity
            button.alpha = active ? 1 : 0.9
        }
    }

    private func togglePendingDeleteSelection(at location: CGPoint) {
        guard let indexPath = tableView.indexPathForRow(at: location) else {
            return
        }

        guard pendingDeleteLastTouchedIndexPath != indexPath else {
            return
        }
        pendingDeleteLastTouchedIndexPath = indexPath

        let entry = filteredEntries()[indexPath.section]
        if pendingDeleteEntryIDs.contains(entry.id) {
            pendingDeleteEntryIDs.remove(entry.id)
            pendingDeleteIndexPaths.remove(indexPath)
            if let cell = tableView.cellForRow(at: indexPath) {
                applyPendingDeleteAppearance(to: cell, selected: false)
            }
            return
        }

        pendingDeleteEntryIDs.insert(entry.id)
        pendingDeleteIndexPaths.insert(indexPath)
        if let cell = tableView.cellForRow(at: indexPath) {
            applyPendingDeleteAppearance(to: cell, selected: true)
        }
        updateNotesTitle()
    }

    private func togglePendingDeleteSelection(at indexPath: IndexPath) {
        guard indexPath.section < filteredEntries().count else {
            return
        }

        let entry = filteredEntries()[indexPath.section]
        if pendingDeleteEntryIDs.contains(entry.id) {
            pendingDeleteEntryIDs.remove(entry.id)
            pendingDeleteIndexPaths.remove(indexPath)
            if let cell = tableView.cellForRow(at: indexPath) {
                applyPendingDeleteAppearance(to: cell, selected: false)
            }
        } else {
            pendingDeleteEntryIDs.insert(entry.id)
            pendingDeleteIndexPaths.insert(indexPath)
            if let cell = tableView.cellForRow(at: indexPath) {
                applyPendingDeleteAppearance(to: cell, selected: true)
            }
        }
        updateNotesTitle()
    }

    private func presentDeleteSelectionConfirmation() {
        guard !pendingDeleteEntryIDs.isEmpty else {
            clearPendingDeleteSelection()
            return
        }

        let count = pendingDeleteEntryIDs.count
        let title = "Удалить"
        let message = count == 1
            ? "Ты точно хочешь удалить эту запись?"
            : "Ты точно хочешь удалить \(count) записей?"

        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel) { _ in
            self.resetSelectionActionButtonsVisualState()
            self.clearPendingDeleteSelection()
        })
        alert.addAction(UIAlertAction(title: "Да", style: .destructive) { _ in
            self.resetSelectionActionButtonsVisualState()
            self.entries.removeAll { self.pendingDeleteEntryIDs.contains($0.id) }
            self.store.save(self.entries)
            self.clearPendingDeleteSelection()
            self.tableView.reloadData()
            self.updateEmptyState()
            self.presentDeletionCelebration(
                title: count == 1 ? "Запись" : "\(count) записей",
                subtitle: "Удаление"
            )
        })
        present(alert, animated: true)
    }

    private func resetSelectionActionButtonsVisualState() {
        selectionDeleteButton.isHighlighted = false
        selectionDeleteButton.isSelected = false
        selectionMenuButton.isHighlighted = false
        selectionMenuButton.isSelected = false
        selectionDeleteTitleLabel.text = "Удалить"
        selectionDeleteTitleLabel.alpha = 1
        selectionDeleteGlassView.alpha = 1
        selectionMenuButton.configuration = makeSelectionMenuConfiguration()
        selectionMenuButton.menu = makeSelectionMenu()
        selectionDeleteButton.layoutIfNeeded()
        selectionMenuButton.layoutIfNeeded()
    }

    private func clearPendingDeleteSelection() {
        for indexPath in pendingDeleteIndexPaths {
            if let cell = tableView.cellForRow(at: indexPath) {
                applyPendingDeleteAppearance(to: cell, selected: false)
            }
        }
        isSelectionModeActive = false
        pendingDeleteEntryIDs.removeAll()
        pendingDeleteIndexPaths.removeAll()
        pendingDeleteLastTouchedIndexPath = nil
        suppressedSelectionTapIndexPath = nil
        updateNotesTitle()
    }

    private func configureEntryGlassBackground(for cell: UITableViewCell) {
        let backgroundTag = 9979
        let glassBackground: UIVisualEffectView

        if let existingBackground = cell.contentView.viewWithTag(backgroundTag) as? UIVisualEffectView {
            glassBackground = existingBackground
        } else {
            let effectView = UIVisualEffectView()
            effectView.tag = backgroundTag
            effectView.translatesAutoresizingMaskIntoConstraints = false
            effectView.isUserInteractionEnabled = false
            effectView.layer.cornerRadius = 24
            effectView.layer.cornerCurve = .continuous
            effectView.clipsToBounds = true

            if #available(iOS 26.0, *) {
                let glassEffect = UIGlassEffect(style: .clear)
                glassEffect.tintColor = UIColor.white.withAlphaComponent(0.11)
                effectView.effect = glassEffect
                effectView.layer.borderWidth = 0.85
                effectView.layer.borderColor = UIColor.white.withAlphaComponent(0.11).cgColor
                effectView.contentView.backgroundColor = UIColor.white.withAlphaComponent(0.012)
            } else {
                effectView.effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
                effectView.layer.borderWidth = 0.65
                effectView.layer.borderColor = UIColor.white.withAlphaComponent(0.09).cgColor
                effectView.contentView.backgroundColor = UIColor.white.withAlphaComponent(0.03)
            }

            cell.contentView.insertSubview(effectView, at: 0)
            NSLayoutConstraint.activate([
                effectView.topAnchor.constraint(equalTo: cell.contentView.topAnchor),
                effectView.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor),
                effectView.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor),
                effectView.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor)
            ])
            glassBackground = effectView
        }

        if let highlightView = glassBackground.contentView.viewWithTag(9980) {
            highlightView.removeFromSuperview()
        }

        cell.backgroundView = nil
        cell.backgroundColor = .clear
        cell.contentView.backgroundColor = .clear
    }

    private func configureEntryChevron(for cell: UITableViewCell) {
        let chevronTag = 9982
        let chevronView: UIImageView

        if let existingChevron = cell.contentView.viewWithTag(chevronTag) as? UIImageView {
            chevronView = existingChevron
        } else {
            let imageView = UIImageView(image: UIImage(systemName: "chevron.right"))
            imageView.tag = chevronTag
            imageView.translatesAutoresizingMaskIntoConstraints = false
            imageView.tintColor = UIColor.secondaryLabel.withAlphaComponent(0.9)
            imageView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
            imageView.isUserInteractionEnabled = false
            cell.contentView.addSubview(imageView)

            NSLayoutConstraint.activate([
                imageView.centerYAnchor.constraint(equalTo: cell.contentView.centerYAnchor),
                imageView.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16)
            ])
            chevronView = imageView
        }

        chevronView.alpha = 0.92
    }

    private func setEntryChevronVisible(_ isVisible: Bool, for cell: UITableViewCell) {
        let chevronTag = 9982
        guard let chevronView = cell.contentView.viewWithTag(chevronTag) else {
            return
        }

        chevronView.isHidden = !isVisible
        chevronView.alpha = isVisible ? 0.92 : 0
    }

    private func applySelectionGlow(to cell: UITableViewCell, active: Bool) {
        let glowTag = 9984
        if let existingGlow = cell.contentView.viewWithTag(glowTag) {
            guard active else {
                UIView.animate(
                    withDuration: 0.24,
                    delay: 0,
                    options: [.beginFromCurrentState, .curveEaseInOut]
                ) {
                    existingGlow.alpha = 0
                    existingGlow.transform = CGAffineTransform(scaleX: 0.96, y: 0.96)
                } completion: { _ in
                    existingGlow.layer.removeAllAnimations()
                    existingGlow.layer.sublayers?.forEach { $0.removeAllAnimations() }
                    existingGlow.removeFromSuperview()
                }
                return
            }
            return
        }

        guard active else {
            return
        }

        let glowView = UIView()
        glowView.tag = glowTag
        glowView.translatesAutoresizingMaskIntoConstraints = false
        glowView.isUserInteractionEnabled = false
        glowView.backgroundColor = .clear
        glowView.clipsToBounds = true
        glowView.layer.cornerRadius = 24
        glowView.layer.cornerCurve = .continuous
        glowView.alpha = 0
        glowView.transform = CGAffineTransform(scaleX: 0.985, y: 0.985)

        let primaryBlobLayer = CAGradientLayer()
        primaryBlobLayer.type = .radial
        primaryBlobLayer.colors = [
            UIColor.systemTeal.withAlphaComponent(0.46).cgColor,
            UIColor.systemBlue.withAlphaComponent(0.3).cgColor,
            UIColor.clear.cgColor
        ]
        primaryBlobLayer.locations = [0, 0.45, 1]
        primaryBlobLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        primaryBlobLayer.endPoint = CGPoint(x: 1, y: 1)
        primaryBlobLayer.opacity = 1.0
        primaryBlobLayer.compositingFilter = "screenBlendMode"

        let secondaryBlobLayer = CAGradientLayer()
        secondaryBlobLayer.type = .radial
        secondaryBlobLayer.colors = [
            UIColor.systemGreen.withAlphaComponent(0.42).cgColor,
            UIColor.systemMint.withAlphaComponent(0.28).cgColor,
            UIColor.clear.cgColor
        ]
        secondaryBlobLayer.locations = [0, 0.4, 1]
        secondaryBlobLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        secondaryBlobLayer.endPoint = CGPoint(x: 1, y: 1)
        secondaryBlobLayer.opacity = 0.92
        secondaryBlobLayer.compositingFilter = "screenBlendMode"

        glowView.layer.addSublayer(primaryBlobLayer)
        glowView.layer.addSublayer(secondaryBlobLayer)

        cell.contentView.insertSubview(glowView, at: 0)
        NSLayoutConstraint.activate([
            glowView.topAnchor.constraint(equalTo: cell.contentView.topAnchor),
            glowView.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor),
            glowView.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor),
            glowView.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor)
        ])
        glowView.layoutIfNeeded()

        let primaryBlobWidth = glowView.bounds.width * CGFloat.random(in: 0.82...1.12)
        let primaryBlobHeight = glowView.bounds.height * CGFloat.random(in: 1.42...1.92)
        let secondaryBlobWidth = glowView.bounds.width * CGFloat.random(in: 0.68...1.02)
        let secondaryBlobHeight = glowView.bounds.height * CGFloat.random(in: 1.18...1.72)
        primaryBlobLayer.frame = CGRect(
            x: glowView.bounds.midX - (primaryBlobWidth / 2),
            y: glowView.bounds.midY - (primaryBlobHeight / 2),
            width: primaryBlobWidth,
            height: primaryBlobHeight
        )
        secondaryBlobLayer.frame = CGRect(
            x: glowView.bounds.midX - (secondaryBlobWidth / 2),
            y: glowView.bounds.midY - (secondaryBlobHeight / 2),
            width: secondaryBlobWidth,
            height: secondaryBlobHeight
        )
        let width = glowView.bounds.width
        let height = glowView.bounds.height
        func randomPoint(in side: CGFloat) -> CGPoint {
            let xRange: ClosedRange<CGFloat> = side < 0.5
                ? width * 0.08...width * 0.48
                : width * 0.52...width * 0.92
            return CGPoint(
                x: CGFloat.random(in: xRange),
                y: CGFloat.random(in: height * 0.16...height * 0.84)
            )
        }

        func moveBlob(_ layer: CAGradientLayer, to target: CGPoint, duration: CFTimeInterval, key: String) {
            let animation = CABasicAnimation(keyPath: "position")
            animation.fromValue = layer.presentation()?.position ?? layer.position
            animation.toValue = target
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.position = target
            layer.add(animation, forKey: key)
        }

        func scheduleRandomPath(for layer: CAGradientLayer, side: CGFloat, key: String) {
            guard layer.superlayer != nil else {
                return
            }

            let target = randomPoint(in: side)
            let duration = CFTimeInterval.random(in: 2.2...4.4)
            moveBlob(layer, to: target, duration: duration, key: key)

            DispatchQueue.main.asyncAfter(deadline: .now() + duration * 0.92) {
                scheduleRandomPath(for: layer, side: side, key: key)
            }
        }

        let primaryScale = CABasicAnimation(keyPath: "transform.scale")
        primaryScale.fromValue = CGFloat.random(in: 0.86...0.98)
        primaryScale.toValue = CGFloat.random(in: 1.06...1.18)
        primaryScale.duration = CFTimeInterval.random(in: 1.5...3.4)
        primaryScale.autoreverses = true
        primaryScale.repeatCount = .infinity
        primaryScale.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

        let secondaryScale = CABasicAnimation(keyPath: "transform.scale")
        secondaryScale.fromValue = CGFloat.random(in: 0.86...0.98)
        secondaryScale.toValue = CGFloat.random(in: 1.06...1.2)
        secondaryScale.duration = CFTimeInterval.random(in: 1.6...3.6)
        secondaryScale.autoreverses = true
        secondaryScale.repeatCount = .infinity
        secondaryScale.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

        let primaryColorSets: [[CGColor]] = [
            [
                UIColor.systemYellow.withAlphaComponent(CGFloat.random(in: 0.34...0.54)).cgColor,
                UIColor.systemOrange.withAlphaComponent(CGFloat.random(in: 0.18...0.32)).cgColor,
                UIColor.clear.cgColor
            ],
            [
                UIColor.systemGreen.withAlphaComponent(CGFloat.random(in: 0.36...0.56)).cgColor,
                UIColor.systemMint.withAlphaComponent(CGFloat.random(in: 0.2...0.34)).cgColor,
                UIColor.clear.cgColor
            ],
            [
                UIColor.systemRed.withAlphaComponent(CGFloat.random(in: 0.32...0.5)).cgColor,
                UIColor.systemPink.withAlphaComponent(CGFloat.random(in: 0.18...0.32)).cgColor,
                UIColor.clear.cgColor
            ],
            [
                UIColor.systemBlue.withAlphaComponent(CGFloat.random(in: 0.36...0.55)).cgColor,
                UIColor.systemCyan.withAlphaComponent(CGFloat.random(in: 0.2...0.36)).cgColor,
                UIColor.clear.cgColor
            ],
            [
                UIColor.systemPurple.withAlphaComponent(CGFloat.random(in: 0.34...0.52)).cgColor,
                UIColor.systemIndigo.withAlphaComponent(CGFloat.random(in: 0.18...0.34)).cgColor,
                UIColor.clear.cgColor
            ]
        ]
        let secondaryColorSets: [[CGColor]] = [
            [
                UIColor.systemBlue.withAlphaComponent(CGFloat.random(in: 0.3...0.48)).cgColor,
                UIColor.systemCyan.withAlphaComponent(CGFloat.random(in: 0.16...0.3)).cgColor,
                UIColor.clear.cgColor
            ],
            [
                UIColor.systemPurple.withAlphaComponent(CGFloat.random(in: 0.3...0.5)).cgColor,
                UIColor.systemIndigo.withAlphaComponent(CGFloat.random(in: 0.16...0.3)).cgColor,
                UIColor.clear.cgColor
            ],
            [
                UIColor.systemYellow.withAlphaComponent(CGFloat.random(in: 0.3...0.48)).cgColor,
                UIColor.systemOrange.withAlphaComponent(CGFloat.random(in: 0.16...0.3)).cgColor,
                UIColor.clear.cgColor
            ],
            [
                UIColor.systemRed.withAlphaComponent(CGFloat.random(in: 0.3...0.48)).cgColor,
                UIColor.systemPink.withAlphaComponent(CGFloat.random(in: 0.16...0.3)).cgColor,
                UIColor.clear.cgColor
            ],
            [
                UIColor.systemGreen.withAlphaComponent(CGFloat.random(in: 0.34...0.52)).cgColor,
                UIColor.systemMint.withAlphaComponent(CGFloat.random(in: 0.18...0.34)).cgColor,
                UIColor.clear.cgColor
            ]
        ]
        func animateBlobColors(_ layer: CAGradientLayer, colorSets: [[CGColor]], key: String) {
            guard layer.superlayer != nil else {
                return
            }

            let nextColors = colorSets.randomElement() ?? colorSets[0]
            let duration = CFTimeInterval.random(in: 2.8...7.0)
            let animation = CABasicAnimation(keyPath: "colors")
            animation.fromValue = layer.presentation()?.value(forKeyPath: "colors") ?? layer.colors
            animation.toValue = nextColors
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.colors = nextColors
            layer.add(animation, forKey: key)

            DispatchQueue.main.asyncAfter(deadline: .now() + duration * 0.95) {
                animateBlobColors(layer, colorSets: colorSets, key: key)
            }
        }

        func animateBlobOpacity(_ layer: CAGradientLayer, key: String) {
            guard layer.superlayer != nil else {
                return
            }

            let nextOpacity = Float.random(in: 0.76...1.0)
            let duration = CFTimeInterval.random(in: 1.4...4.4)
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = layer.presentation()?.opacity ?? layer.opacity
            animation.toValue = nextOpacity
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.opacity = nextOpacity
            layer.add(animation, forKey: key)

            DispatchQueue.main.asyncAfter(deadline: .now() + duration * 0.95) {
                animateBlobOpacity(layer, key: key)
            }
        }

        scheduleRandomPath(for: primaryBlobLayer, side: 0, key: "selectionBlobLiveMove")
        scheduleRandomPath(for: secondaryBlobLayer, side: 1, key: "selectionSecondBlobLiveMove")
        animateBlobColors(primaryBlobLayer, colorSets: primaryColorSets, key: "selectionBlobLiveColors")
        animateBlobColors(secondaryBlobLayer, colorSets: secondaryColorSets, key: "selectionSecondBlobLiveColors")
        animateBlobOpacity(primaryBlobLayer, key: "selectionBlobLiveOpacity")
        animateBlobOpacity(secondaryBlobLayer, key: "selectionSecondBlobLiveOpacity")
        primaryBlobLayer.add(primaryScale, forKey: "selectionBlobScale")
        secondaryBlobLayer.add(secondaryScale, forKey: "selectionSecondBlobScale")

        UIView.animate(
            withDuration: 0.24,
            delay: 0,
            options: [.beginFromCurrentState, .curveEaseOut]
        ) {
            glowView.alpha = 1
            glowView.transform = .identity
        }
    }

    private func applyCompletedBadge(to cell: UITableViewCell, isCompleted: Bool) {
        let badgeTag = 9983
        if let existingBadge = cell.contentView.viewWithTag(badgeTag) {
            if !isCompleted {
                existingBadge.removeFromSuperview()
                return
            }
            existingBadge.removeFromSuperview()
        }

        guard isCompleted else {
            return
        }

        let badge = UIVisualEffectView()
        badge.tag = badgeTag
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.clipsToBounds = true
        badge.layer.cornerRadius = 11
        badge.layer.cornerCurve = .continuous
        badge.isUserInteractionEnabled = false

        if #available(iOS 26.0, *) {
            let glassEffect = UIGlassEffect(style: .clear)
            glassEffect.tintColor = UIColor.systemGreen.withAlphaComponent(0.1)
            badge.effect = glassEffect
        } else {
            badge.effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
            badge.contentView.backgroundColor = UIColor.systemGreen.withAlphaComponent(0.08)
            badge.layer.borderWidth = 0.7
            badge.layer.borderColor = UIColor.systemGreen.withAlphaComponent(0.18).cgColor
        }

        let imageView = UIImageView(image: UIImage(systemName: "checkmark"))
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.tintColor = UIColor.systemGreen.withAlphaComponent(0.95)
        imageView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 11, weight: .bold)
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = "Выполнено"
        label.font = .preferredFont(forTextStyle: .caption1)
        label.textColor = UIColor.systemGreen.withAlphaComponent(0.95)
        badge.contentView.addSubview(imageView)
        badge.contentView.addSubview(label)
        cell.contentView.addSubview(badge)

        NSLayoutConstraint.activate([
            badge.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 6),
            badge.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 10),
            badge.heightAnchor.constraint(equalToConstant: 26),

            imageView.leadingAnchor.constraint(equalTo: badge.contentView.leadingAnchor, constant: 8),
            imageView.centerYAnchor.constraint(equalTo: badge.contentView.centerYAnchor),

            label.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 5),
            label.trailingAnchor.constraint(equalTo: badge.contentView.trailingAnchor, constant: -9),
            label.centerYAnchor.constraint(equalTo: badge.contentView.centerYAnchor)
        ])
    }

    private func applyPendingDeleteAppearance(to cell: UITableViewCell, selected: Bool) {
        configureEntryGlassBackground(for: cell)
        configureEntryChevron(for: cell)
        applySelectionGlow(to: cell, active: selected)
        var background = cell.backgroundConfiguration ?? UIBackgroundConfiguration.listCell()
        background.cornerRadius = 24
        background.backgroundColor = .clear
        background.strokeColor = .clear
        background.strokeWidth = 0
        cell.backgroundConfiguration = background
        cell.accessoryType = .none

        let badgeTag = 9981
        if let existingBadge = cell.contentView.viewWithTag(badgeTag) {
            if !selected {
                UIView.animate(withDuration: 0.18, animations: {
                    existingBadge.alpha = 0
                    existingBadge.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
                }, completion: { _ in
                    existingBadge.removeFromSuperview()
                })
            }
            if !selected {
                return
            }
            existingBadge.removeFromSuperview()
        }
        guard selected else {
            return
        }

        let badge = UIVisualEffectView()
        badge.tag = badgeTag
        badge.translatesAutoresizingMaskIntoConstraints = false
        if #available(iOS 26.0, *) {
            let glassEffect = UIGlassEffect(style: .clear)
            glassEffect.tintColor = UIColor.white.withAlphaComponent(0.08)
            glassEffect.isInteractive = true
            badge.effect = glassEffect
            badge.layer.borderWidth = 0
            badge.layer.borderColor = UIColor.clear.cgColor
            badge.backgroundColor = .clear
            badge.contentView.backgroundColor = .clear
        } else {
            badge.effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
            badge.layer.borderWidth = 0.8
            badge.layer.borderColor = UIColor.white.withAlphaComponent(0.16).cgColor
            badge.backgroundColor = .clear
            badge.contentView.backgroundColor = UIColor.white.withAlphaComponent(0.025)
        }
        badge.layer.cornerRadius = 12
        badge.layer.cornerCurve = .continuous
        badge.clipsToBounds = true
        badge.isUserInteractionEnabled = false

        let iconView = UIImageView(image: UIImage(systemName: "checkmark"))
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.tintColor = .label
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        badge.contentView.addSubview(iconView)
        cell.contentView.addSubview(badge)

        let sheenView = UIView()
        sheenView.translatesAutoresizingMaskIntoConstraints = false
        sheenView.isUserInteractionEnabled = false
        sheenView.backgroundColor = UIColor.white.withAlphaComponent(0.16)
        sheenView.layer.cornerCurve = .continuous
        sheenView.layer.cornerRadius = 5
        sheenView.transform = CGAffineTransform(rotationAngle: -0.35)
        badge.contentView.addSubview(sheenView)

        NSLayoutConstraint.activate([
            badge.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 10),
            badge.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -40),
            badge.widthAnchor.constraint(equalToConstant: 24),
            badge.heightAnchor.constraint(equalToConstant: 24),

            sheenView.leadingAnchor.constraint(equalTo: badge.contentView.leadingAnchor, constant: 4),
            sheenView.topAnchor.constraint(equalTo: badge.contentView.topAnchor, constant: 3),
            sheenView.widthAnchor.constraint(equalToConstant: 11),
            sheenView.heightAnchor.constraint(equalToConstant: 6),

            iconView.centerXAnchor.constraint(equalTo: badge.contentView.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: badge.contentView.centerYAnchor)
        ])

        badge.alpha = 0
        badge.transform = CGAffineTransform(scaleX: 0.78, y: 0.78)
        UIView.animate(
            withDuration: 0.26,
            delay: 0,
            usingSpringWithDamping: 0.78,
            initialSpringVelocity: 0.14,
            options: [.beginFromCurrentState, .curveEaseOut]
        ) {
            badge.alpha = 1
            badge.transform = .identity
        }

        let badgeBreathing = CABasicAnimation(keyPath: "transform.scale")
        badgeBreathing.fromValue = 1.0
        badgeBreathing.toValue = 1.06
        badgeBreathing.duration = 1.9
        badgeBreathing.autoreverses = true
        badgeBreathing.repeatCount = .infinity
        badgeBreathing.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        badge.layer.add(badgeBreathing, forKey: "selectionBadgeBreathing")

        let iconPulse = CABasicAnimation(keyPath: "opacity")
        iconPulse.fromValue = 0.88
        iconPulse.toValue = 1.0
        iconPulse.duration = 1.6
        iconPulse.autoreverses = true
        iconPulse.repeatCount = .infinity
        iconPulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        iconView.layer.add(iconPulse, forKey: "selectionBadgeIconPulse")

        let sheenPulse = CABasicAnimation(keyPath: "opacity")
        sheenPulse.fromValue = 0.18
        sheenPulse.toValue = 0.42
        sheenPulse.duration = 1.5
        sheenPulse.autoreverses = true
        sheenPulse.repeatCount = .infinity
        sheenPulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        sheenView.layer.add(sheenPulse, forKey: "selectionBadgeSheen")
    }
}

extension ViewController: UITableViewDataSource {
    func numberOfSections(in tableView: UITableView) -> Int {
        filteredEntries().count
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        1
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "VoiceCell", for: indexPath)
        let entry = filteredEntries()[indexPath.section]
        cell.layer.removeAllAnimations()
        cell.contentView.layer.removeAllAnimations()
        cell.transform = .identity
        cell.alpha = 1
        cell.contentView.transform = .identity
        cell.contentView.alpha = 1
        var content = cell.defaultContentConfiguration()
        content.text = entry.cardDisplayText
        content.textProperties.font = .preferredFont(forTextStyle: .body)
        content.textProperties.numberOfLines = 3
        content.textProperties.lineBreakMode = .byTruncatingTail
        content.directionalLayoutMargins.top = entry.isCompleted ? 38 : 10
        content.directionalLayoutMargins.bottom = 10
        content.directionalLayoutMargins.leading = 16
        content.directionalLayoutMargins.trailing = (isCompletedFilterSelected || entry.isCompleted) ? 16 : 34
        content.secondaryText = entry.isCompleted ? nil : (isCompletedFilterSelected ? nil : secondaryText(for: entry))
        content.secondaryTextProperties.numberOfLines = 2
        content.secondaryTextProperties.lineBreakMode = .byWordWrapping
        cell.contentConfiguration = content
        var background = UIBackgroundConfiguration.listCell()
        background.cornerRadius = 24
        background.backgroundColor = .clear
        cell.backgroundConfiguration = background
        cell.clipsToBounds = false
        configureEntryGlassBackground(for: cell)
        let isPendingDeleteSelected = pendingDeleteEntryIDs.contains(entry.id)
        applyPendingDeleteAppearance(to: cell, selected: isPendingDeleteSelected)
        applyCompletedBadge(to: cell, isCompleted: entry.isCompleted && !isPendingDeleteSelected)
        setEntryChevronVisible(!isCompletedFilterSelected && !entry.isCompleted, for: cell)
        return cell
    }
}

extension ViewController: UITableViewDelegate {
    private var keepsCompletedEntriesVisibleInCurrentFilter: Bool {
        selectedFilter == nil && !isCompletedFilterSelected
    }

    private func deleteEntry(at indexPath: IndexPath, from tableView: UITableView) {
        let entry = filteredEntries()[indexPath.section]
        let sourceSnapshot = tableView.cellForRow(at: indexPath)?.contentView.snapshotView(afterScreenUpdates: false)
        let sourceFrame = tableView.cellForRow(at: indexPath).map { view.convert($0.contentView.bounds, from: $0.contentView) }
        entries.removeAll { $0.id == entry.id }
        store.save(entries)
        reminderScheduler.removeNotification(for: entry.id)
        tableView.deleteSections(IndexSet(integer: indexPath.section), with: .automatic)
        updateEmptyState()
        presentDeletionCelebration(
            title: entry.text,
            subtitle: entry.isCompleted ? "Выполнено" : secondaryText(for: entry),
            sourceSnapshot: sourceSnapshot,
            sourceFrame: sourceFrame
        )
    }

    private func completeEntry(at indexPath: IndexPath, from tableView: UITableView) {
        let entry = filteredEntries()[indexPath.section]

        guard let cell = tableView.cellForRow(at: indexPath) else {
            guard let entryIndex = entries.firstIndex(where: { $0.id == entry.id }) else {
                return
            }
            entries[entryIndex].isCompleted = true
            store.save(entries)
            reminderScheduler.updateNotification(for: entries[entryIndex])
            if keepsCompletedEntriesVisibleInCurrentFilter {
                tableView.reloadData()
            }
            updateEmptyState()
            presentCompletionCelebration()
            return
        }

        UIView.animateKeyframes(
            withDuration: 0.52,
            delay: 0,
            options: [.calculationModeCubic, .beginFromCurrentState]
        ) {
            UIView.addKeyframe(withRelativeStartTime: 0, relativeDuration: 0.44) {
                cell.contentView.transform = CGAffineTransform(scaleX: 0.985, y: 0.985).translatedBy(x: 18, y: 0)
            }

            UIView.addKeyframe(withRelativeStartTime: 0.28, relativeDuration: 0.72) {
                cell.contentView.alpha = 0
                cell.contentView.transform = CGAffineTransform(scaleX: 0.92, y: 0.92).translatedBy(x: 84, y: 0)
            }
        } completion: { _ in
            guard let entryIndex = self.entries.firstIndex(where: { $0.id == entry.id }) else {
                return
            }
            self.entries[entryIndex].isCompleted = true
            self.store.save(self.entries)
            self.reminderScheduler.updateNotification(for: self.entries[entryIndex])
            if self.keepsCompletedEntriesVisibleInCurrentFilter {
                tableView.reloadData()
            } else {
                tableView.deleteSections(IndexSet(integer: indexPath.section), with: .fade)
            }
            self.updateEmptyState()
            self.presentCompletionCelebration()
        }
    }

    private func sourceViewForEntryTransition(entryID: UUID) -> UIView? {
        let visibleEntries = filteredEntries()
        guard let section = visibleEntries.firstIndex(where: { $0.id == entryID }) else {
            return nil
        }
        let indexPath = IndexPath(row: 0, section: section)
        return tableView.cellForRow(at: indexPath)?.contentView
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        let entry = filteredEntries()[indexPath.section]
        if isSelectionModeActive {
            if suppressedSelectionTapIndexPath == indexPath {
                suppressedSelectionTapIndexPath = nil
                return
            }
            togglePendingDeleteSelection(at: indexPath)
            if pendingDeleteEntryIDs.isEmpty {
                clearPendingDeleteSelection()
            }
            return
        }
        if isCompletedFilterSelected || entry.isCompleted {
            return
        }

        lightImpactFeedback.impactOccurred()
        prepareFeedbackGenerators()
        detailTransitionSourceFrame = tableView.cellForRow(at: indexPath)?.superview?.convert(tableView.cellForRow(at: indexPath)?.frame ?? .zero, to: nil)
        detailTransitionDelegate.sourceFrameProvider = { [weak self] in
            self?.detailTransitionSourceFrame
        }
        let detailController = EntryDetailViewController(entry: entry) { [weak self] updatedEntry in
            self?.updateEntry(updatedEntry)
        }
        let navigationController = UINavigationController(rootViewController: detailController)
        navigationController.view.backgroundColor = .black
        if #available(iOS 18.0, *) {
            navigationController.preferredTransition = .zoom { [weak self] context in
                guard let self,
                      let navigationController = context.zoomedViewController as? UINavigationController,
                      let detailController = navigationController.viewControllers.first as? EntryDetailViewController else {
                    return nil
                }
                return self.sourceViewForEntryTransition(entryID: detailController.entryIDForTransition)
            }
            navigationController.modalPresentationStyle = .fullScreen
            navigationController.transitioningDelegate = nil
        } else {
            detailTransitionSourceFrame = tableView.cellForRow(at: indexPath)?.superview?.convert(tableView.cellForRow(at: indexPath)?.frame ?? .zero, to: nil)
            detailTransitionDelegate.sourceFrameProvider = { [weak self] in
                self?.detailTransitionSourceFrame
            }
            navigationController.modalPresentationStyle = .custom
            navigationController.transitioningDelegate = detailTransitionDelegate
        }
        present(navigationController, animated: true)
    }


    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let deleteAction = UIContextualAction(style: .destructive, title: "Удалить") { [weak self] _, _, completion in
            guard let self else {
                completion(false)
                return
            }

            let alert = UIAlertController(
                title: "Удалить",
                message: "Ты точно хочешь удалить эту запись?",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "Отмена", style: .cancel) { _ in
                completion(false)
            })
            alert.addAction(UIAlertAction(title: "Да", style: .destructive) { _ in
                self.deleteEntry(at: indexPath, from: tableView)
                completion(true)
            })
            self.present(alert, animated: true)
        }

        deleteAction.backgroundColor = .systemRed
        let configuration = UISwipeActionsConfiguration(actions: [deleteAction])
        configuration.performsFirstActionWithFullSwipe = true
        return configuration
    }

    func tableView(_ tableView: UITableView, leadingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let entry = filteredEntries()[indexPath.section]
        guard !entry.isCompleted else {
            return nil
        }

        let completeAction = UIContextualAction(style: .normal, title: "Готово") { [weak self] _, _, completion in
            guard let self else {
                completion(false)
                return
            }

            self.completeEntry(at: indexPath, from: tableView)
            completion(true)
        }

        completeAction.backgroundColor = UIColor.systemGreen.withAlphaComponent(0.9)
        let configuration = UISwipeActionsConfiguration(actions: [completeAction])
        configuration.performsFirstActionWithFullSwipe = true
        return configuration
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        6
    }

    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        .leastNormalMagnitude
    }
}

final class AboutViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        configureView()
    }

    private func configureView() {
        view.backgroundColor = .systemBackground
        title = "О приложении"
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(handleClose))

        let textView = UITextView()
        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.isEditable = false
        textView.alwaysBounceVertical = true
        textView.backgroundColor = .clear
        textView.font = .preferredFont(forTextStyle: .body)
        textView.textContainerInset = UIEdgeInsets(top: 20, left: 16, bottom: 20, right: 16)
        textView.text =
        """
        NoGoToG

        Приложение помогает быстро сохранять голосовые и текстовые записи и автоматически раскладывать их по категориям.

        Конфиденциальность

        Приложение использует микрофон и распознавание речи только для создания записей по действию пользователя.
        Записи сохраняются локально на устройстве.
        Приложение не отправляет ваши записи на ваш собственный сервер и не создает аккаунт пользователя.

        Что важно

        Если удалить приложение, локально сохраненные записи тоже удалятся.
        Для публикации в App Store сюда нужно будет добавить ссылку на полноценную политику конфиденциальности.
        """

        view.addSubview(textView)

        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            textView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            textView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    @objc
    private func handleClose() {
        dismiss(animated: true)
    }
}

final class EntryDetailViewController: UIViewController {
    private let reminderScheduler = ReminderScheduler()
    private let textView = UITextView()
    private let kindLabel = UILabel()
    private let deadlineLabel = UILabel()
    private let addSubtaskButton = UIButton(type: .system)
    private let revealPasswordButton = UIControl()
    private let revealPasswordGlassView = UIVisualEffectView()
    private let revealPasswordTitleLabel = UILabel()
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let emptyLabel = UILabel()
    private var tableTopConstraint: NSLayoutConstraint?
    private var textViewHeightConstraint: NSLayoutConstraint?
    private var addSubtaskHeightConstraint: NSLayoutConstraint?
    private var revealPasswordHeightConstraint: NSLayoutConstraint?
    private var deadlineHeightConstraint: NSLayoutConstraint?
    private var isPasswordVisible = false
    private var isPasswordVisibilityAnimating = false
    private let deadlineFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    private var entry: VoiceEntry
    private let onSave: (VoiceEntry) -> Void
    var entryIDForTransition: UUID { entry.id }

    init(entry: VoiceEntry, onSave: @escaping (VoiceEntry) -> Void) {
        self.entry = entry
        self.onSave = onSave
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        configureView()
        configureTableView()
        updateEmptyState()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateTextViewHeight(animated: false)
    }

    private func configureView() {
        view.backgroundColor = .black
        title = entry.kind == .task ? "Задача" : entry.kind.title
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(handleClose))
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            image: makeMoreButtonImage(),
            style: .plain,
            target: self,
            action: #selector(handleMoreTap)
        )
        navigationItem.leftBarButtonItem?.tintColor = .clear

        kindLabel.translatesAutoresizingMaskIntoConstraints = false
        kindLabel.font = .preferredFont(forTextStyle: .headline)
        kindLabel.numberOfLines = 0
        kindLabel.text = "Категория: \(entry.kind.title)"
        kindLabel.textColor = .label

        deadlineLabel.translatesAutoresizingMaskIntoConstraints = false
        deadlineLabel.font = .preferredFont(forTextStyle: .subheadline)
        deadlineLabel.numberOfLines = 0
        if let deadline = entry.deadline {
            deadlineLabel.text = "\(entry.kind == .reminder ? "Напомнить в" : "Выполнить до"): \(deadlineFormatter.string(from: deadline))"
        } else {
            deadlineLabel.text = "Срок выполнения пока не указан."
        }

        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.isEditable = false
        textView.font = .preferredFont(forTextStyle: .body)
        textView.backgroundColor = .secondarySystemBackground
        textView.layer.cornerRadius = 16
        textView.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        textView.text = displayTextForCurrentEntry()

        revealPasswordButton.translatesAutoresizingMaskIntoConstraints = false
        revealPasswordButton.clipsToBounds = true
        revealPasswordButton.layer.cornerCurve = .continuous
        revealPasswordButton.layer.cornerRadius = 16
        revealPasswordButton.addTarget(self, action: #selector(handleRevealPasswordTap), for: .touchUpInside)

        revealPasswordGlassView.translatesAutoresizingMaskIntoConstraints = false
        revealPasswordGlassView.isUserInteractionEnabled = false
        revealPasswordGlassView.clipsToBounds = true
        revealPasswordGlassView.layer.cornerCurve = .continuous
        revealPasswordGlassView.layer.cornerRadius = 16
        if #available(iOS 26.0, *) {
            revealPasswordGlassView.effect = UIGlassEffect()
        } else {
            revealPasswordGlassView.effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
            revealPasswordGlassView.contentView.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.78)
            revealPasswordGlassView.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
            revealPasswordGlassView.layer.borderWidth = 1
        }

        revealPasswordTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        revealPasswordTitleLabel.text = "Показать пароль"
        revealPasswordTitleLabel.textColor = .label
        revealPasswordTitleLabel.font = .preferredFont(forTextStyle: .body)
        revealPasswordTitleLabel.textAlignment = .center
        revealPasswordTitleLabel.numberOfLines = 1
        revealPasswordTitleLabel.adjustsFontForContentSizeCategory = true
        revealPasswordGlassView.contentView.addSubview(revealPasswordTitleLabel)
        revealPasswordButton.addSubview(revealPasswordGlassView)

        addSubtaskButton.translatesAutoresizingMaskIntoConstraints = false
        addSubtaskButton.configuration = makeGlassButtonConfiguration(title: "Добавить подзадачу")
        addSubtaskButton.addTarget(self, action: #selector(handleAddSubtaskTap), for: .touchUpInside)

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = .clear

        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.text = "Пока нет подзадач."
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0

        view.addSubview(kindLabel)
        view.addSubview(textView)
        view.addSubview(revealPasswordButton)
        view.addSubview(deadlineLabel)
        view.addSubview(addSubtaskButton)
        view.addSubview(tableView)
        view.addSubview(emptyLabel)

        revealPasswordHeightConstraint = revealPasswordButton.heightAnchor.constraint(equalToConstant: 44)
        deadlineHeightConstraint = deadlineLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 0)
        addSubtaskHeightConstraint = addSubtaskButton.heightAnchor.constraint(equalToConstant: 50)
        textViewHeightConstraint = textView.heightAnchor.constraint(equalToConstant: 96)
        tableTopConstraint = tableView.topAnchor.constraint(equalTo: addSubtaskButton.bottomAnchor, constant: 16)

        NSLayoutConstraint.activate([
            kindLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 20),
            kindLabel.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            kindLabel.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),

            textView.topAnchor.constraint(equalTo: kindLabel.bottomAnchor, constant: 12),
            textView.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            textViewHeightConstraint!,

            revealPasswordButton.topAnchor.constraint(equalTo: textView.bottomAnchor, constant: 12),
            revealPasswordButton.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            revealPasswordButton.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            revealPasswordHeightConstraint!,

            revealPasswordGlassView.topAnchor.constraint(equalTo: revealPasswordButton.topAnchor),
            revealPasswordGlassView.leadingAnchor.constraint(equalTo: revealPasswordButton.leadingAnchor),
            revealPasswordGlassView.trailingAnchor.constraint(equalTo: revealPasswordButton.trailingAnchor),
            revealPasswordGlassView.bottomAnchor.constraint(equalTo: revealPasswordButton.bottomAnchor),

            revealPasswordTitleLabel.centerXAnchor.constraint(equalTo: revealPasswordGlassView.contentView.centerXAnchor),
            revealPasswordTitleLabel.centerYAnchor.constraint(equalTo: revealPasswordGlassView.contentView.centerYAnchor),
            revealPasswordTitleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: revealPasswordGlassView.contentView.leadingAnchor, constant: 14),
            revealPasswordTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: revealPasswordGlassView.contentView.trailingAnchor, constant: -14),

            deadlineLabel.topAnchor.constraint(equalTo: revealPasswordButton.bottomAnchor, constant: 12),
            deadlineLabel.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            deadlineLabel.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            deadlineHeightConstraint!,

            addSubtaskButton.topAnchor.constraint(equalTo: deadlineLabel.bottomAnchor, constant: 16),
            addSubtaskButton.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            addSubtaskButton.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            addSubtaskHeightConstraint!,

            tableTopConstraint!,
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: tableView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.layoutMarginsGuide.leadingAnchor),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.layoutMarginsGuide.trailingAnchor)
        ])

        updatePasswordControls()
    }

    private func makeGlassButtonConfiguration(title: String) -> UIButton.Configuration {
        let configuration: UIButton.Configuration
        if #available(iOS 26.0, *) {
            configuration = .clearGlass()
        } else {
            configuration = .plain()
        }

        var updatedConfiguration = configuration
        updatedConfiguration.title = title
        updatedConfiguration.cornerStyle = .large

        if #unavailable(iOS 26.0) {
            updatedConfiguration.baseBackgroundColor = UIColor.systemBackground.withAlphaComponent(0.78)
            updatedConfiguration.baseForegroundColor = .label
            updatedConfiguration.background.strokeColor = UIColor.white.withAlphaComponent(0.22)
            updatedConfiguration.background.strokeWidth = 1
            updatedConfiguration.background.visualEffect = UIBlurEffect(style: .systemUltraThinMaterialDark)
        }

        return updatedConfiguration
    }

    private func refreshDeadlineLabel() {
        if let deadline = entry.deadline {
            deadlineLabel.text = "\(entry.kind == .reminder ? "Напомнить в" : "Выполнить до"): \(deadlineFormatter.string(from: deadline))"
        } else {
            deadlineLabel.text = "Срок выполнения пока не указан."
        }
    }

    private func makeMoreButtonImage() -> UIImage? {
        let size = CGSize(width: 32, height: 32)
        let renderer = UIGraphicsImageRenderer(size: size)

        return renderer.image { context in
            let bounds = CGRect(origin: .zero, size: size)
            let circleRect = bounds.insetBy(dx: 1, dy: 1)

            UIColor.systemBackground.withAlphaComponent(0.18).setFill()
            UIBezierPath(ovalIn: circleRect).fill()

            let dotColor = UIColor.label
            let dotDiameter: CGFloat = 4.5
            let dotSpacing: CGFloat = 5.5
            let totalWidth = (dotDiameter * 3) + (dotSpacing * 2)
            let startX = (size.width - totalWidth) / 2
            let y = (size.height - dotDiameter) / 2

            for index in 0..<3 {
                let x = startX + CGFloat(index) * (dotDiameter + dotSpacing)
                let dotRect = CGRect(x: x, y: y, width: dotDiameter, height: dotDiameter)
                dotColor.setFill()
                UIBezierPath(ovalIn: dotRect).fill()
            }
        }.withRenderingMode(.alwaysOriginal)
    }

    private func configureTableView() {
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "SubtaskCell")
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 60
    }

    private func updateEmptyState() {
        let isPasswordEntry = entry.kind == .password
        emptyLabel.text = "Пока нет подзадач."
        emptyLabel.isHidden = isPasswordEntry || !entry.subtasks.isEmpty
        tableView.isHidden = false
        addSubtaskButton.isHidden = isPasswordEntry
        addSubtaskHeightConstraint?.constant = isPasswordEntry ? 0 : 50
        tableTopConstraint?.constant = isPasswordEntry ? 0 : 16
    }

    private func displayTextForCurrentEntry() -> String {
        entry.kind == .password ? entry.passwordDetailText(isPasswordVisible: isPasswordVisible) : entry.text
    }

    private func passwordDetailText(passwordText: String) -> String {
        guard let passwordParts = entry.passwordParts else {
            return entry.text
        }

        return "От: \(passwordParts.service)\nПароль: \(passwordText)"
    }

    private func maskedPasswordText(for password: String) -> String {
        String(repeating: "•", count: password.count)
    }

    private func updateTextViewHeight(animated: Bool) {
        let availableWidth = view.layoutMarginsGuide.layoutFrame.width
        guard availableWidth > 0 else {
            return
        }

        let fittingSize = CGSize(width: availableWidth, height: CGFloat.greatestFiniteMagnitude)
        let contentHeight = ceil(textView.sizeThatFits(fittingSize).height)
        let minimumHeight: CGFloat = 72
        let maximumHeight = max(140, view.bounds.height * 0.34)
        let targetHeight = min(max(contentHeight, minimumHeight), maximumHeight)

        textView.isScrollEnabled = contentHeight > maximumHeight
        guard textViewHeightConstraint?.constant != targetHeight else {
            return
        }

        textViewHeightConstraint?.constant = targetHeight
        guard animated else {
            return
        }

        UIView.animate(
            withDuration: 0.24,
            delay: 0,
            options: [.beginFromCurrentState, .curveEaseInOut]
        ) {
            self.view.layoutIfNeeded()
        }
    }

    private func updatePasswordControls() {
        let isPasswordEntry = entry.kind == .password
        revealPasswordButton.isHidden = !isPasswordEntry
        revealPasswordHeightConstraint?.constant = isPasswordEntry ? 44 : 0
        deadlineLabel.isHidden = isPasswordEntry
        deadlineHeightConstraint?.constant = isPasswordEntry ? 0 : 0
        revealPasswordTitleLabel.text = isPasswordVisible ? "Скрыть пароль" : "Показать пароль"
        textView.text = displayTextForCurrentEntry()
        updateTextViewHeight(animated: false)
    }

    private func animateRevealPasswordTitle(to visible: Bool) {
        let nextTitle = visible ? "Скрыть пароль" : "Показать пароль"
        let exitOffset: CGFloat = visible ? -5 : 5
        let enterOffset: CGFloat = visible ? 5 : -5

        UIView.animate(
            withDuration: 0.14,
            delay: 0,
            options: [.beginFromCurrentState, .curveEaseIn]
        ) {
            self.revealPasswordTitleLabel.alpha = 0
            self.revealPasswordTitleLabel.transform = CGAffineTransform(translationX: 0, y: exitOffset)
        } completion: { _ in
            self.revealPasswordTitleLabel.text = nextTitle
            self.revealPasswordTitleLabel.transform = CGAffineTransform(translationX: 0, y: enterOffset)

            UIView.animate(
                withDuration: 0.24,
                delay: 0,
                usingSpringWithDamping: 0.88,
                initialSpringVelocity: 0.08,
                options: [.beginFromCurrentState, .curveEaseOut]
            ) {
                self.revealPasswordTitleLabel.alpha = 1
                self.revealPasswordTitleLabel.transform = .identity
            }
        }
    }

    private func animatePasswordVisibilityChange(to visible: Bool) {
        guard let password = entry.passwordParts?.password, !isPasswordVisibilityAnimating else {
            isPasswordVisible = visible
            updatePasswordControls()
            return
        }

        isPasswordVisibilityAnimating = true
        revealPasswordButton.isEnabled = false
        animateRevealPasswordTitle(to: visible)
        let passwordCharacters = Array(password)
        let maskedCharacters = Array(maskedPasswordText(for: password))
        let stepCount = max(passwordCharacters.count, maskedCharacters.count, 1)

        for step in 0...stepCount {
            DispatchQueue.main.asyncAfter(deadline: .now() + (Double(step) * 0.026)) { [weak self] in
                guard let self else { return }
                let visibleCount = visible ? step : max(stepCount - step, 0)
                var animatedPassword = ""

                for index in 0..<stepCount {
                    if index < visibleCount, index < passwordCharacters.count {
                        animatedPassword.append(passwordCharacters[index])
                    } else if index < maskedCharacters.count {
                        animatedPassword.append(maskedCharacters[index])
                    } else {
                        animatedPassword.append("•")
                    }
                }

                self.textView.text = self.passwordDetailText(passwordText: animatedPassword)

                if step == stepCount {
                    self.isPasswordVisible = visible
                    self.revealPasswordButton.isEnabled = true
                    self.isPasswordVisibilityAnimating = false
                    self.textView.text = self.displayTextForCurrentEntry()
                    self.updateTextViewHeight(animated: true)
                }
            }
        }
    }

    @objc
    private func handleRevealPasswordTap() {
        animatePasswordVisibilityChange(to: !isPasswordVisible)
    }

    @objc
    private func handleClose() {
        dismiss(animated: true)
    }

    @objc
    private func handleMoreTap() {
        let alert = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: self.entry.kind == .password ? "Изменить пароль" : "Изменить текст", style: .default) { _ in
            self.presentEditTextAlert()
        })
        if self.entry.kind != .password {
            alert.addAction(UIAlertAction(title: self.entry.kind == .reminder ? "Изменить дату напоминания" : "Изменить срок выполнения", style: .default) { _ in
                self.handleDeadlineTap()
            })
        }
        alert.addAction(UIAlertAction(title: "Поменять тип записи", style: .default) { _ in
            self.presentKindPicker()
        })
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel))

        if let popover = alert.popoverPresentationController {
            popover.barButtonItem = navigationItem.leftBarButtonItem
        }

        present(alert, animated: true)
    }

    private func presentEditTextAlert() {
        let alert = UIAlertController(
            title: entry.kind == .password ? "Изменить пароль" : "Изменить запись",
            message: entry.kind == .password ? nil : "Отредактируй текст и сохрани изменения.",
            preferredStyle: .alert
        )
        if entry.kind == .password {
            let passwordParts = entry.passwordParts
            alert.addTextField { textField in
                textField.placeholder = "Введите пароль от:"
                textField.text = passwordParts?.service
                textField.autocapitalizationType = .sentences
                textField.clearButtonMode = .whileEditing
            }
            alert.addTextField { textField in
                textField.placeholder = "Введите пароль"
                textField.text = passwordParts?.password
                textField.autocapitalizationType = .none
                textField.autocorrectionType = .no
                textField.clearButtonMode = .whileEditing
            }
        } else {
            alert.addTextField { textField in
                textField.text = self.entry.text
                textField.autocapitalizationType = .sentences
                textField.clearButtonMode = .whileEditing
            }
        }

        let saveAction = UIAlertAction(title: "Сохранить", style: .default) { [weak self, weak alert] _ in
            guard let self else { return }
            let newText: String
            if self.entry.kind == .password {
                let service = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let password = alert?.textFields?.dropFirst().first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !service.isEmpty, !password.isEmpty else {
                    return
                }
                newText = "\(service)\n\(password)"
            } else {
                guard let editedText = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !editedText.isEmpty else {
                    return
                }
                newText = editedText
            }

            self.entry.text = newText
            self.updatePasswordControls()
            self.onSave(self.entry)
            self.reminderScheduler.updateNotification(for: self.entry)
        }

        alert.addAction(saveAction)
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel))
        present(alert, animated: true)
    }

    private func presentKindPicker() {
        let alert = UIAlertController(title: "Поменять тип записи", message: nil, preferredStyle: .actionSheet)

        for kind in VoiceEntryKind.allCases {
            let actionTitle = kind == entry.kind ? "\(kind.title) ✓" : kind.title
            alert.addAction(UIAlertAction(title: actionTitle, style: .default) { _ in
                self.entry.kind = kind
                self.isPasswordVisible = false
                self.title = kind == .task ? "Задача" : kind.title
                self.kindLabel.text = "Категория: \(kind.title)"
                self.kindLabel.textColor = .label
                self.refreshDeadlineLabel()
                self.updatePasswordControls()
                self.updateEmptyState()
                self.onSave(self.entry)
                self.reminderScheduler.updateNotification(for: self.entry)

                if kind == .reminder, self.entry.deadline == nil {
                    self.handleDeadlineTap()
                }
            })
        }

        let completedTitle = entry.isCompleted ? "Выполнено ✓" : "Выполнено"
        alert.addAction(UIAlertAction(title: completedTitle, style: .default) { _ in
            self.entry.isCompleted = true
            self.kindLabel.text = "Категория: Выполнено"
            self.refreshDeadlineLabel()
            self.onSave(self.entry)
            self.reminderScheduler.updateNotification(for: self.entry)
            self.presentCompletionCelebration()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.82) {
                self.dismiss(animated: true)
            }
        })

        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel))

        if let popover = alert.popoverPresentationController {
            popover.barButtonItem = navigationItem.leftBarButtonItem
        }

        present(alert, animated: true)
    }

    private func presentCompletionCelebration() {
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.isUserInteractionEnabled = false
        container.alpha = 0
        view.addSubview(container)

        NSLayoutConstraint.activate([
            container.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            container.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -32),
            container.widthAnchor.constraint(equalToConstant: 180),
            container.heightAnchor.constraint(equalToConstant: 180)
        ])

        let blobView = UIVisualEffectView()
        blobView.translatesAutoresizingMaskIntoConstraints = false
        blobView.clipsToBounds = true
        blobView.layer.cornerCurve = .continuous
        blobView.layer.cornerRadius = 43
        blobView.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
        if #available(iOS 26.0, *) {
            let glassEffect = UIGlassEffect(style: .clear)
            glassEffect.tintColor = UIColor.white.withAlphaComponent(0.06)
            blobView.effect = glassEffect
        } else {
            blobView.effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
            blobView.contentView.backgroundColor = UIColor.white.withAlphaComponent(0.03)
            blobView.layer.borderWidth = 0.8
            blobView.layer.borderColor = UIColor.white.withAlphaComponent(0.1).cgColor
        }
        container.addSubview(blobView)

        let blobWidthConstraint = blobView.widthAnchor.constraint(equalToConstant: 86)
        let blobHeightConstraint = blobView.heightAnchor.constraint(equalToConstant: 86)

        let highlightView = UIView()
        highlightView.translatesAutoresizingMaskIntoConstraints = false
        highlightView.isUserInteractionEnabled = false
        highlightView.backgroundColor = UIColor.white.withAlphaComponent(0.18)
        highlightView.layer.cornerCurve = .continuous
        highlightView.layer.cornerRadius = 10
        highlightView.transform = CGAffineTransform(rotationAngle: -0.28)
        blobView.contentView.addSubview(highlightView)

        let checkmarkView = UIImageView(image: UIImage(systemName: "checkmark"))
        checkmarkView.translatesAutoresizingMaskIntoConstraints = false
        checkmarkView.tintColor = UIColor.white.withAlphaComponent(0.96)
        checkmarkView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 31, weight: .semibold)
        checkmarkView.alpha = 0
        checkmarkView.transform = CGAffineTransform(scaleX: 0.78, y: 0.78)
        blobView.contentView.addSubview(checkmarkView)

        let sparkleLeading = UIImageView(image: UIImage(systemName: "sparkles"))
        sparkleLeading.translatesAutoresizingMaskIntoConstraints = false
        sparkleLeading.tintColor = UIColor.white.withAlphaComponent(0.58)
        sparkleLeading.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 12, weight: .regular)
        sparkleLeading.alpha = 0
        container.addSubview(sparkleLeading)

        let sparkleTrailing = UIImageView(image: UIImage(systemName: "sparkles"))
        sparkleTrailing.translatesAutoresizingMaskIntoConstraints = false
        sparkleTrailing.tintColor = UIColor.white.withAlphaComponent(0.46)
        sparkleTrailing.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 10, weight: .regular)
        sparkleTrailing.alpha = 0
        container.addSubview(sparkleTrailing)

        NSLayoutConstraint.activate([
            blobView.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            blobView.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            blobWidthConstraint,
            blobHeightConstraint,

            highlightView.leadingAnchor.constraint(equalTo: blobView.contentView.leadingAnchor, constant: 16),
            highlightView.topAnchor.constraint(equalTo: blobView.contentView.topAnchor, constant: 10),
            highlightView.widthAnchor.constraint(equalToConstant: 44),
            highlightView.heightAnchor.constraint(equalToConstant: 14),

            checkmarkView.centerXAnchor.constraint(equalTo: blobView.contentView.centerXAnchor),
            checkmarkView.centerYAnchor.constraint(equalTo: blobView.contentView.centerYAnchor),
            sparkleLeading.centerXAnchor.constraint(equalTo: blobView.leadingAnchor, constant: -8),
            sparkleLeading.centerYAnchor.constraint(equalTo: blobView.topAnchor, constant: 8),
            sparkleTrailing.centerXAnchor.constraint(equalTo: blobView.trailingAnchor, constant: 8),
            sparkleTrailing.centerYAnchor.constraint(equalTo: blobView.topAnchor, constant: -2)
        ])

        AudioServicesPlaySystemSound(1113)
        UIView.animate(
            withDuration: 0.42,
            delay: 0,
            usingSpringWithDamping: 0.84,
            initialSpringVelocity: 0.08,
            options: [.beginFromCurrentState, .curveEaseOut]
        ) {
            container.alpha = 1
            blobView.transform = .identity
            blobWidthConstraint.constant = 92
            blobHeightConstraint.constant = 72
            blobView.layer.cornerRadius = 36
            highlightView.alpha = 0.64
            container.layoutIfNeeded()
        }

        UIView.animate(
            withDuration: 0.3,
            delay: 0.18,
            usingSpringWithDamping: 0.9,
            initialSpringVelocity: 0.06,
            options: [.beginFromCurrentState, .curveEaseOut]
        ) {
            blobWidthConstraint.constant = 86
            blobHeightConstraint.constant = 86
            blobView.layer.cornerRadius = 43
            highlightView.transform = CGAffineTransform(rotationAngle: -0.2).scaledBy(x: 0.76, y: 0.82)
            highlightView.alpha = 0.34
            container.layoutIfNeeded()
        }

        UIView.animate(
            withDuration: 0.22,
            delay: 0.26,
            usingSpringWithDamping: 0.92,
            initialSpringVelocity: 0.04,
            options: [.beginFromCurrentState, .curveEaseOut]
        ) {
            checkmarkView.alpha = 1
            checkmarkView.transform = .identity
        }

        UIView.animate(
            withDuration: 0.26,
            delay: 0.34,
            options: [.beginFromCurrentState, .curveEaseOut]
        ) {
            sparkleLeading.alpha = 0.9
            sparkleLeading.transform = CGAffineTransform(translationX: -6, y: -7)
            sparkleTrailing.alpha = 0.8
            sparkleTrailing.transform = CGAffineTransform(translationX: 6, y: -6)
        }

        UIView.animate(
            withDuration: 0.28,
            delay: 0.7,
            options: [.beginFromCurrentState, .curveEaseIn]
        ) {
            container.alpha = 0
            blobView.transform = CGAffineTransform(scaleX: 0.96, y: 0.96).translatedBy(x: 0, y: -5)
            sparkleLeading.alpha = 0
            sparkleTrailing.alpha = 0
            highlightView.alpha = 0.12
        } completion: { _ in
            container.removeFromSuperview()
        }
    }

    @objc
    private func handleAddSubtaskTap() {
        let alert = UIAlertController(title: "Новая подзадача", message: "Введите, что нужно сделать внутри этой задачи.", preferredStyle: .alert)
        alert.addTextField { textField in
            textField.placeholder = "Например: собрать материалы"
            textField.autocapitalizationType = .sentences
            textField.clearButtonMode = .whileEditing
        }

        let saveAction = UIAlertAction(title: "Добавить", style: .default) { [weak self, weak alert] _ in
            guard let self, let text = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return
            }

            self.entry.kind = .task
            self.entry.subtasks.append(VoiceSubtask(title: text))
            self.title = "Задача"
            self.kindLabel.text = "Категория: \(self.entry.kind.title)"
            self.kindLabel.textColor = .label
            self.onSave(self.entry)
            self.tableView.reloadData()
            self.updateEmptyState()
        }

        alert.addAction(saveAction)
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel))
        present(alert, animated: true)
    }

    @objc
    private func handleDeadlineTap() {
        let deadlineController = TaskDeadlineViewController(
            taskText: entry.text,
            promptTitle: entry.kind == .reminder ? "Когда напомнить" : "Выполнить до",
            initialDate: entry.deadline,
            allowsSkipping: false
        ) { [weak self] deadline in
            guard let self else {
                return
            }

            self.entry.deadline = deadline
            self.refreshDeadlineLabel()
            self.title = self.entry.kind == .task ? "Задача" : self.entry.kind.title
            self.onSave(self.entry)
            self.reminderScheduler.updateNotification(for: self.entry)
            self.updateEmptyState()
        }
        let navigationController = UINavigationController(rootViewController: deadlineController)
        navigationController.modalPresentationStyle = UIModalPresentationStyle.fullScreen
        present(navigationController, animated: true)
    }
}

final class TaskDeadlineViewController: UIViewController {
    private let scrollView = UIScrollView()
    private let contentView = UIView()
    private let taskTextLabel = UILabel()
    private let promptLabel = UILabel()
    private let yearLabel = UILabel()
    private let monthLabel = UILabel()
    private let dayLabel = UILabel()
    private let hourLabel = UILabel()
    private let minuteLabel = UILabel()
    private let pickerView = UIPickerView()
    private let pickerSelectionBubble = UIVisualEffectView()
    private let saveHandler: (Date?) -> Void
    private let taskText: String
    private let promptTitle: String
    private let initialDate: Date?
    private let allowsSkipping: Bool
    private let calendar = Calendar(identifier: .gregorian)
    private let monthSymbols = ["Янв", "Фев", "Мар", "Апр", "Май", "Июн", "Июл", "Авг", "Сен", "Окт", "Ноя", "Дек"]
    private let yearAnchor = Calendar(identifier: .gregorian).component(.year, from: Date())
    private let componentWidths: [CGFloat] = [72, 72, 52, 52, 56]
    private let headerCenterAdjustments: [CGFloat] = [13, 27, 27, 27, 27]
    private let loopingYearRowCount = 20001
    private let loopingMonthRowCount = 2400
    private let loopingHourRowCount = 24 * 200
    private let loopingMinuteRowCount = 60 * 200
    private let loopingDayBaseMultiplier = 200
    private var selectedYear: Int
    private var selectedMonth: Int
    private var selectedDay: Int
    private var selectedHour: Int
    private var selectedMinute: Int

    init(taskText: String, promptTitle: String = "Выполнить до", initialDate: Date? = nil, allowsSkipping: Bool = true, saveHandler: @escaping (Date?) -> Void) {
        let baseDate = max(initialDate ?? Date(), Date())
        let calendar = Calendar(identifier: .gregorian)
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: baseDate)

        self.taskText = taskText
        self.promptTitle = promptTitle
        self.initialDate = initialDate
        self.allowsSkipping = allowsSkipping
        self.saveHandler = saveHandler
        self.selectedYear = components.year ?? calendar.component(.year, from: Date())
        self.selectedMonth = components.month ?? 1
        self.selectedDay = components.day ?? 1
        self.selectedHour = components.hour ?? 12
        self.selectedMinute = components.minute ?? 0
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        configureView()
    }

    private func configureView() {
        view.backgroundColor = .systemBackground
        title = promptTitle
        if allowsSkipping {
            navigationItem.leftBarButtonItems = [
                UIBarButtonItem(title: "Отмена", style: .plain, target: self, action: #selector(handleCancel)),
                UIBarButtonItem(title: "Не добавлять", style: .plain, target: self, action: #selector(handleSkipDeadline))
            ]
        } else {
            navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Отмена", style: .plain, target: self, action: #selector(handleCancel))
        }
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "checkmark"),
            style: .plain,
            target: self,
            action: #selector(handleSave)
        )

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        scrollView.keyboardDismissMode = .onDrag

        contentView.translatesAutoresizingMaskIntoConstraints = false

        taskTextLabel.translatesAutoresizingMaskIntoConstraints = false
        taskTextLabel.font = .preferredFont(forTextStyle: .body)
        taskTextLabel.numberOfLines = 0
        taskTextLabel.text = taskText

        promptLabel.translatesAutoresizingMaskIntoConstraints = false
        promptLabel.font = .preferredFont(forTextStyle: .body)
        promptLabel.numberOfLines = 0
        let displayPrompt = promptTitle == "Когда напомнить" ? "Напомнить в" : promptTitle
        promptLabel.text = "\(displayPrompt):"

        [yearLabel, monthLabel, dayLabel, hourLabel, minuteLabel].forEach { label in
            label.translatesAutoresizingMaskIntoConstraints = false
            label.font = .preferredFont(forTextStyle: .caption1)
            label.textColor = .secondaryLabel
            label.textAlignment = .center
        }
        yearLabel.text = "Год"
        monthLabel.text = "Месяц"
        dayLabel.text = "День"
        hourLabel.text = "Час"
        minuteLabel.text = "Минута"

        pickerView.translatesAutoresizingMaskIntoConstraints = false
        pickerView.dataSource = self
        pickerView.delegate = self
        pickerView.backgroundColor = .clear

        pickerSelectionBubble.translatesAutoresizingMaskIntoConstraints = false
        if #available(iOS 26.0, *) {
            let glassEffect = UIGlassEffect(style: .clear)
            glassEffect.tintColor = UIColor.white.withAlphaComponent(0.08)
            glassEffect.isInteractive = true
            pickerSelectionBubble.effect = glassEffect
        } else {
            pickerSelectionBubble.effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
            pickerSelectionBubble.layer.borderWidth = 0.8
            pickerSelectionBubble.layer.borderColor = UIColor.white.withAlphaComponent(0.12).cgColor
            pickerSelectionBubble.backgroundColor = UIColor.white.withAlphaComponent(0.015)
            pickerSelectionBubble.contentView.backgroundColor = .clear
        }
        pickerSelectionBubble.layer.cornerRadius = 23
        pickerSelectionBubble.layer.cornerCurve = .continuous
        pickerSelectionBubble.clipsToBounds = true
        if #available(iOS 26.0, *) {
            pickerSelectionBubble.layer.borderWidth = 0
            pickerSelectionBubble.layer.borderColor = UIColor.clear.cgColor
            pickerSelectionBubble.backgroundColor = .clear
            pickerSelectionBubble.contentView.backgroundColor = .clear
        }
        pickerSelectionBubble.layer.shadowOpacity = 0
        pickerSelectionBubble.isUserInteractionEnabled = false

        view.addSubview(scrollView)
        scrollView.addSubview(contentView)
        contentView.addSubview(taskTextLabel)
        contentView.addSubview(promptLabel)
        contentView.addSubview(yearLabel)
        contentView.addSubview(monthLabel)
        contentView.addSubview(dayLabel)
        contentView.addSubview(hourLabel)
        contentView.addSubview(minuteLabel)
        contentView.addSubview(pickerSelectionBubble)
        contentView.addSubview(pickerView)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            contentView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            contentView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),

            taskTextLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 24),
            taskTextLabel.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            taskTextLabel.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),

            promptLabel.topAnchor.constraint(equalTo: taskTextLabel.bottomAnchor, constant: 20),
            promptLabel.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            promptLabel.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),

            yearLabel.topAnchor.constraint(equalTo: promptLabel.bottomAnchor, constant: 20),
            yearLabel.centerXAnchor.constraint(equalTo: pickerView.leadingAnchor, constant: (componentWidths[0] / 2) + headerCenterAdjustments[0]),
            yearLabel.widthAnchor.constraint(equalToConstant: componentWidths[0]),

            monthLabel.topAnchor.constraint(equalTo: yearLabel.topAnchor),
            monthLabel.centerXAnchor.constraint(equalTo: pickerView.leadingAnchor, constant: componentWidths[0] + (componentWidths[1] / 2) + headerCenterAdjustments[1]),
            monthLabel.widthAnchor.constraint(equalToConstant: componentWidths[1]),

            dayLabel.topAnchor.constraint(equalTo: yearLabel.topAnchor),
            dayLabel.centerXAnchor.constraint(equalTo: pickerView.leadingAnchor, constant: componentWidths[0] + componentWidths[1] + (componentWidths[2] / 2) + headerCenterAdjustments[2]),
            dayLabel.widthAnchor.constraint(equalToConstant: componentWidths[2]),

            hourLabel.topAnchor.constraint(equalTo: yearLabel.topAnchor),
            hourLabel.centerXAnchor.constraint(equalTo: pickerView.leadingAnchor, constant: componentWidths[0] + componentWidths[1] + componentWidths[2] + (componentWidths[3] / 2) + headerCenterAdjustments[3]),
            hourLabel.widthAnchor.constraint(equalToConstant: componentWidths[3]),

            minuteLabel.topAnchor.constraint(equalTo: yearLabel.topAnchor),
            minuteLabel.centerXAnchor.constraint(equalTo: pickerView.leadingAnchor, constant: componentWidths[0] + componentWidths[1] + componentWidths[2] + componentWidths[3] + (componentWidths[4] / 2) + headerCenterAdjustments[4]),
            minuteLabel.widthAnchor.constraint(equalToConstant: componentWidths[4]),

            pickerView.topAnchor.constraint(equalTo: yearLabel.bottomAnchor, constant: 8),
            pickerView.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            pickerView.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            pickerView.heightAnchor.constraint(equalToConstant: 220),
            pickerView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -24),

            pickerSelectionBubble.leadingAnchor.constraint(equalTo: pickerView.leadingAnchor, constant: 6),
            pickerSelectionBubble.trailingAnchor.constraint(equalTo: pickerView.trailingAnchor, constant: -6),
            pickerSelectionBubble.centerYAnchor.constraint(equalTo: pickerView.centerYAnchor),
            pickerSelectionBubble.heightAnchor.constraint(equalToConstant: 46)
        ])
        syncPickerSelection()
        pickerView.subviews.forEach { subview in
            if subview.bounds.height < 46 {
                subview.backgroundColor = .clear
            }
        }
        contentView.bringSubviewToFront(pickerView)
    }

    private func syncPickerSelection() {
        let middleYearRow = loopingYearRowCount / 2
        pickerView.selectRow(middleYearRow + (selectedYear - yearAnchor), inComponent: 0, animated: false)
        let middleMonthRow = loopingMonthRowCount / 2
        pickerView.selectRow(middleMonthRow + selectedMonth - 1, inComponent: 1, animated: false)
        let middleDayRow = (daysInSelectedMonth() * loopingDayBaseMultiplier) / 2
        pickerView.selectRow(middleDayRow + selectedDay - 1, inComponent: 2, animated: false)
        let middleHourRow = loopingHourRowCount / 2
        pickerView.selectRow(middleHourRow + selectedHour, inComponent: 3, animated: false)
        let middleMinuteRow = loopingMinuteRowCount / 2
        pickerView.selectRow(middleMinuteRow + selectedMinute, inComponent: 4, animated: false)
    }

    private func daysInSelectedMonth() -> Int {
        var components = DateComponents()
        components.year = selectedYear
        components.month = selectedMonth
        let date = calendar.date(from: components) ?? Date()
        return calendar.range(of: .day, in: .month, for: date)?.count ?? 31
    }

    private func selectedDate() -> Date {
        let clampedDay = min(selectedDay, daysInSelectedMonth())
        var components = DateComponents()
        components.year = selectedYear
        components.month = selectedMonth
        components.day = clampedDay
        components.hour = selectedHour
        components.minute = selectedMinute
        let candidate = calendar.date(from: components) ?? Date()
        return max(candidate, Date())
    }

    private func clampSelectionToNow() -> Bool {
        let now = Date()
        let currentComponents = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: now)
        let clampedDay = min(selectedDay, daysInSelectedMonth())

        var selectedComponents = DateComponents()
        selectedComponents.year = selectedYear
        selectedComponents.month = selectedMonth
        selectedComponents.day = clampedDay
        selectedComponents.hour = selectedHour
        selectedComponents.minute = selectedMinute

        guard let candidate = calendar.date(from: selectedComponents), candidate < now else {
            return false
        }

        selectedYear = currentComponents.year ?? selectedYear
        selectedMonth = currentComponents.month ?? selectedMonth
        selectedDay = currentComponents.day ?? clampedDay
        selectedHour = currentComponents.hour ?? selectedHour
        selectedMinute = currentComponents.minute ?? selectedMinute
        return true
    }

    @objc
    private func handleCancel() {
        dismiss(animated: true)
    }

    @objc
    private func handleSave() {
        saveHandler(selectedDate())
        dismiss(animated: true)
    }

    @objc
    private func handleSkipDeadline() {
        saveHandler(nil)
        dismiss(animated: true)
    }
}

extension TaskDeadlineViewController: UIPickerViewDataSource {
    func numberOfComponents(in pickerView: UIPickerView) -> Int {
        5
    }

    func pickerView(_ pickerView: UIPickerView, numberOfRowsInComponent component: Int) -> Int {
        switch component {
        case 0:
            return loopingYearRowCount
        case 1:
            return loopingMonthRowCount
        case 2:
            return daysInSelectedMonth() * loopingDayBaseMultiplier
        case 3:
            return loopingHourRowCount
        case 4:
            return loopingMinuteRowCount
        default:
            return 0
        }
    }
}

extension TaskDeadlineViewController: UIPickerViewDelegate {
    func pickerView(_ pickerView: UIPickerView, widthForComponent component: Int) -> CGFloat {
        componentWidths[component]
    }

    func pickerView(_ pickerView: UIPickerView, rowHeightForComponent component: Int) -> CGFloat {
        38
    }

    func pickerView(_ pickerView: UIPickerView, viewForRow row: Int, forComponent component: Int, reusing view: UIView?) -> UIView {
        let label = (view as? UILabel) ?? UILabel()
        label.textAlignment = .center
        label.font = UIFont.monospacedDigitSystemFont(ofSize: 18, weight: .regular)
        label.textColor = .label
        label.frame = CGRect(x: 0, y: 0, width: componentWidths[component], height: 38)

        switch component {
        case 0:
            label.text = String(yearAnchor + (row - (loopingYearRowCount / 2)))
        case 1:
            label.text = monthSymbols[row % monthSymbols.count].capitalized
        case 2:
            label.text = String((row % daysInSelectedMonth()) + 1)
        case 3:
            label.text = String(format: "%02d", row % 24)
        case 4:
            label.text = String(format: "%02d", row % 60)
        default:
            label.text = nil
        }

        return label
    }

    func pickerView(_ pickerView: UIPickerView, didSelectRow row: Int, inComponent component: Int) {
        switch component {
        case 0:
            selectedYear = yearAnchor + (row - (loopingYearRowCount / 2))
        case 1:
            selectedMonth = (row % monthSymbols.count) + 1
        case 2:
            selectedDay = (row % daysInSelectedMonth()) + 1
        case 3:
            selectedHour = row % 24
        case 4:
            selectedMinute = row % 60
        default:
            break
        }

        let maxDay = daysInSelectedMonth()
        if selectedDay > maxDay {
            selectedDay = maxDay
        }

        if clampSelectionToNow() {
            pickerView.reloadComponent(2)
            syncPickerSelection()
            return
        }

        if component == 1 {
            let normalizedMonth = row % monthSymbols.count
            let middleMonthRow = loopingMonthRowCount / 2
            pickerView.selectRow(middleMonthRow + normalizedMonth, inComponent: 1, animated: false)
        }
        pickerView.reloadComponent(2)
        if component == 2 || component == 1 {
            let normalizedDay = selectedDay - 1
            let middleDayRow = (daysInSelectedMonth() * loopingDayBaseMultiplier) / 2
            pickerView.selectRow(middleDayRow + normalizedDay, inComponent: 2, animated: false)
        }
        if component == 3 {
            let middleHourRow = loopingHourRowCount / 2
            pickerView.selectRow(middleHourRow + selectedHour, inComponent: 3, animated: false)
        }
        if component == 4 {
            let middleMinuteRow = loopingMinuteRowCount / 2
            pickerView.selectRow(middleMinuteRow + selectedMinute, inComponent: 4, animated: false)
        }
    }
}

extension EntryDetailViewController: UITableViewDataSource {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        entry.subtasks.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "SubtaskCell", for: indexPath)
        let subtask = entry.subtasks[indexPath.row]
        var content = cell.defaultContentConfiguration()
        content.text = subtask.title
        content.textProperties.numberOfLines = 0
        content.textProperties.lineBreakMode = .byWordWrapping
        content.secondaryText = subtask.isDone ? "Выполнено" : "Подзадача"
        content.secondaryTextProperties.numberOfLines = 1
        cell.contentConfiguration = content
        cell.accessoryType = subtask.isDone ? .checkmark : .none
        return cell
    }
}

extension EntryDetailViewController: UITableViewDelegate {
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        entry.subtasks[indexPath.row].isDone.toggle()
        onSave(entry)
        tableView.reloadRows(at: [indexPath], with: .automatic)
    }

    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let deleteAction = UIContextualAction(style: .destructive, title: "Удалить") { [weak self] _, _, completion in
            guard let self else {
                completion(false)
                return
            }

            self.entry.subtasks.remove(at: indexPath.row)
            self.onSave(self.entry)
            tableView.deleteRows(at: [indexPath], with: .automatic)
            self.updateEmptyState()
            completion(true)
        }

        return UISwipeActionsConfiguration(actions: [deleteAction])
    }
}
