//
//  MeetingViewController.swift
//  VideoSDK_Example
//
//  Created by VideoSDK Team on 13/09/21.
//  Copyright © 2021 Zujo Tech Pvt Ltd. All rights reserved.
//

import UIKit
import VideoSDKRTC
import AVFoundation
import WebRTC

struct MeetingData {
    let token: String
    let name: String
    let meetingId: String
    let micEnabled: Bool
    let cameraEnabled: Bool
    var isAudioCall = false
}

enum MenuOption: String {
    case startRecording = "Start Recording"
    case stopRecording = "Stop Recording"
    case startLivestream = "Start Livestream"
    case stopLivestream = "Stop Livestream"
    case toggleMic = "Toggle Mic"
    case toggleWebcam = "Toggle Webcam"
    case remove = "Remove"
    case leaveMeeting = "Leave"
    case endMeeting = "End Meeting"

    var style: UIAlertAction.Style {
        switch self {
        case .stopRecording, .stopLivestream, .remove, .endMeeting:
            return .destructive
        default:
            return .default
        }
    }
}

private let reuseIdentifier = "ParticipantViewCell"
private let addStreamOutputSegueIdentifier = "Add Livestream Outputs"
private let recordingWebhookUrl = "https://www.google.com"
private let CHAT_TOPIC = "CHAT"

class MeetingViewController: UIViewController, UICollectionViewDataSource {

    // MARK: - View

    @IBOutlet weak var collectionView: UICollectionView!
    @IBOutlet weak var screenSharingView: ScreenSharingView!
    @IBOutlet weak var buttonsView: UIView!

    /// View for handling meeting controls consists of Mic, Video, and End buttons
    lazy var buttonControlsView: ButtonControlsView! = { [weak self] in
        HippoCallClientBundle.loadNib("ButtonControlsView", owner: self as Any, as: ButtonControlsView.self)
    }()


    // MARK: - Properties

    /// Meeting data - required to start
    var meetingData: MeetingData!

    /// current meeting reference
    var meeting: Meeting?

    /// keep track of participant indexPath for reference
    private var indexPaths: [String : IndexPath] = [:]

    /// video participants including self to show in Grid
    private var participants: [Participant] = []

    /// keep track of recording
    private var recordingStarted = false

    /// keep track of livestream
    private var liveStreamStarted = false

    // update events to other user
    weak var delegate: JitsiConfrenceCallViewDelegate?

    //enable disable chat
    var isChatEnabled: Bool = UserDefaults.standard.value(forKey: "enable_chat_in_call") as? Bool ?? false
    
    private var isCameraOn = false

    
    var meetingDuration: TimeInterval = 0 * 60 // 10 minutes, set your desired value here (in seconds)
    private var audioRouteObserver: NSObjectProtocol?
    private var hasJoinedMeeting = false
    /// Set once the meeting is being left. A join that completes after this is left
    /// again at once, so the camera cannot stay on with no screen to turn it off.
    private var isLeaving = false
    /// Set once `leave()` has been sent, so a second hang-up path does not leave again.
    private var hasRequestedLeave = false
    /// Set once the call screen has been asked to close, so it is closed only once.
    private var hasClosedScreen = false
    /// Meetings that were left but have not confirmed it yet. Holding them keeps their
    /// listener alive after the screen is gone, so a late join is still left.
    private static var meetingsBeingLeft: [MeetingViewController] = []
    static let leaveConfirmTimeout: TimeInterval = 15
    /// Pause before `leave()`. VideoSDKRTC (Mediasoup) aborts the app when it closes
    /// our streams while another stream change on the same connection is still running,
    /// e.g. the other person's stream being removed because they just hung up.
    static let leaveDelay: TimeInterval = 1
    private var shouldUnmuteAfterJoin = false
    private(set) var isMinimized = false
    private(set) var miniPlayer: MeetingMiniPlayer?
    /// UIKit stops retaining the container once it is dismissed.
    private var minimizedNavigation: UINavigationController?
    var presentCallScreen: (UINavigationController) -> Void = { navigation in
        CallClient.shared.getLastVisibleController()?.present(navigation, animated: true, completion: nil)
    }
    private var remoteVideoTrack: RTCVideoTrack?
    private var remoteVideoParticipantID: String?

    /// Chat messages received on CHAT_TOPIC (history + live). VideoSDKRTC 3.x
    /// removed `pubsub.getMessagesForTopic`, so the chat screen is seeded from here.
    private var chatMessages: [PubSubMessage] = []

    /// How long a 1:1 call waits in the room for the other person before leaving.
    static let noShowTimeout: TimeInterval = 30
    private var noShowWorkItem: DispatchWorkItem?

    /// A 1:1 call (not a group call, not a meeting opened from a link).
    private var isOneToOneCall: Bool {
        let manager = JitsiCallManager.shared
        return manager.activeCall != nil && manager.activeCall?.isGroupCall != true && !manager.isCallJoinedFromLink
    }

    // MARK: - Life Cycle

    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()

        // setup
        setupUI()
        setupActions()
        addAudioChangeObserver()

        // config
        VideoSDK.config(token: meetingData.token)
        
        // When meeting starts:
        if meetingDuration != 0.0{
            MeetingTimerManager.shared.start(duration: meetingDuration) { [weak self] in
                self?.endMeeting()
            }
        }
     
        // init meeting
        initializeMeeting()
       
        UIApplication.shared.isIdleTimerDisabled = true
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.navigationBar.isHidden = true

        buttonControlsView.unreadMessageView.isHidden = true
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        navigationController?.navigationBar.isHidden = false
    }

    deinit {
        if let observer = audioRouteObserver {
            NotificationCenter.default.removeObserver(observer)
            audioRouteObserver = nil
        }
    }

    override func prepare(for segue: UIStoryboardSegue, sender: Any?) {
        super.prepare(for: segue, sender: sender)

        guard let navigationController = segue.destination as? UINavigationController,
              let addStreamsController = navigationController.viewControllers.first as? AddStreamOutputiewController
        else { return }

        addStreamsController.onStart = { [weak self] streamOutputs in
            if !streamOutputs.isEmpty {
                self?.meeting?.startLivestream(outputs: streamOutputs)
            } else {
                self?.showAlert(title: "Error", message: "Add stream outputs to start livestream.")
            }
        }
    }


    // MARK: - Meeting

    // MARK: - Minimize

    /// Hides the full call screen while the meeting keeps running.
    @objc func minimizeCall() {
        guard !isMinimized else { return }
        isMinimized = true
        minimizedNavigation = navigationController
        let showPlayer: () -> Void = { [weak self] in self?.showMiniPlayerIfNeeded() }
        if let navigation = navigationController, navigation.presentingViewController != nil {
            navigation.dismiss(animated: true, completion: showPlayer)
        } else {
            showPlayer()
        }
    }

    func restoreFromMiniPlayer() {
        guard isMinimized else { return }
        let navigation = minimizedNavigation
        removeMiniPlayer()
        guard let callScreen = navigation, callScreen.presentingViewController == nil else { return }
        presentCallScreen(callScreen)
    }

    func removeMiniPlayer() {
        isMinimized = false
        minimizedNavigation = nil
        miniPlayer?.remove()
        miniPlayer = nil
    }

    func setMiniPlayerHidden(_ hidden: Bool) {
        miniPlayer?.setHidden(hidden)
    }

    /// Alerts raised while minimized appear over the screen the user is viewing.
    override func present(_ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        if isMinimized, let visible = CallClient.shared.getLastVisibleController(), visible !== self {
            visible.present(viewControllerToPresent, animated: flag, completion: completion)
        } else {
            super.present(viewControllerToPresent, animated: flag, completion: completion)
        }
    }

    private func showMiniPlayerIfNeeded() {
        guard isMinimized, miniPlayer == nil, JitsiCallManager.shared.videoSdkView === self else { return }
        let player = MeetingMiniPlayer(title: miniPlayerTitle, videoTrack: remoteVideoTrack) { [weak self] in
            self?.restoreFromMiniPlayer()
        }
        miniPlayer = player
        player.show()
    }

    private var miniPlayerTitle: String {
        participants.first(where: { !$0.isLocal })?.displayName ?? meetingData?.name ?? "Call"
    }

    private func updateMiniPlayer() {
        miniPlayer?.update(title: miniPlayerTitle, videoTrack: remoteVideoTrack)
    }

    private func updateRemoteVideo(_ stream: MediaStream, participant: Participant, enabled: Bool) {
        guard !participant.isLocal, case .state(value: .video) = stream.kind else { return }
        if enabled, let track = stream.track as? RTCVideoTrack {
            remoteVideoTrack = track
            remoteVideoParticipantID = participant.id
        } else if remoteVideoParticipantID == participant.id {
            remoteVideoTrack = nil
            remoteVideoParticipantID = nil
        }
        updateMiniPlayer()
    }

    private func addMinimizeButton() {
        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setImage(UIImage(systemName: "chevron.left"), for: .normal)
        button.tintColor = .white
        button.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        button.layer.cornerRadius = 20
        button.accessibilityLabel = "Minimize call"
        button.addTarget(self, action: #selector(minimizeCall), for: .touchUpInside)
        view.addSubview(button)
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            button.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            button.widthAnchor.constraint(equalToConstant: 40),
            button.heightAnchor.constraint(equalToConstant: 40)
        ])
    }

    /// A voice call has no camera, so its camera controls are not shown.
    func applyCallTypeToControls() {
        let isAudioCall = meetingData.isAudioCall
        buttonControlsView.videoButton.isHidden = isAudioCall
        buttonControlsView.cameraButton.isHidden = isAudioCall
    }

    /// Hangs up, leaves the room and closes this screen.
    func endMeeting() {
        delegate?.userDidTerminatedConference()
        closeMeeting()
    }

    /// Clears the call state for this meeting. Safe to call more than once.
    func finishMeeting() {
        JitsiCallManager.shared.videoSdkMeetingDidEnd(self)
    }

    func micPermissionGranted() {
        if isViewLoaded {
            buttonControlsView.micEnabled = true
        }
        if hasJoinedMeeting {
            meeting?.unmuteMic()
        } else {
            shouldUnmuteAfterJoin = true
        }
    }

    private func closeMeeting() {
        cancelNoShowTimer()
        leaveAndReleaseMedia()
        finishMeeting()
        closeCallScreen()
    }

    /// The other person hung up: leave the room and go back to the screen the call
    /// was opened from (the chat).
    func closeAfterRemoteHangup() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.closeAfterRemoteHangup() }
            return
        }
        removeMiniPlayer()
        leaveAndReleaseMedia()
        closeCallScreen()
    }

    /// Closes the call screen and nothing under it. `dismiss` on this controller would
    /// be passed up to the chat screen once the call screen is already gone, so each
    /// later hang-up callback would close one more screen.
    private func closeCallScreen() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.closeCallScreen() }
            return
        }
        guard !hasClosedScreen else { return }
        hasClosedScreen = true
        removeMiniPlayer()
        let callScreen: UIViewController = navigationController ?? self
        guard let presenter = callScreen.presentingViewController, !callScreen.isBeingDismissed else { return }
        presenter.dismiss(animated: true, completion: nil)
    }

    /// Turns the camera and mic off and leaves the room. The meeting listener is kept,
    /// so a join that was still connecting is left as soon as it completes.
    /// Safe to call more than once: the room is left only once.
    func leaveAndReleaseMedia() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.leaveAndReleaseMedia() }
            return
        }
        isLeaving = true
        cancelNoShowTimer()
        guard !hasRequestedLeave else { return }
        hasRequestedLeave = true
        if !MeetingViewController.meetingsBeingLeft.contains(where: { $0 === self }) {
            MeetingViewController.meetingsBeingLeft.append(self)
            DispatchQueue.main.asyncAfter(deadline: .now() + MeetingViewController.leaveConfirmTimeout) { [weak self] in
                self?.stopHoldingAfterLeave()
            }
        }
        guard let meeting = meeting else { return }
        meeting.localParticipant.removeEventListener(self)
        // Only `leave()`: it closes camera and mic itself. Calling disableWebcam/muteMic
        // first starts more stream changes that race with it and crash Mediasoup.
        // `meetingsBeingLeft` keeps this controller alive until it runs.
        NSLog("[HippoCall] leaving meeting in %.1fs meeting=%@", MeetingViewController.leaveDelay, meetingData.meetingId)
        DispatchQueue.main.asyncAfter(deadline: .now() + MeetingViewController.leaveDelay) {
            meeting.leave()
        }
    }

    private func initializeMeeting() {

        // initialize
        meeting = VideoSDK.initMeeting(
            meetingId: meetingData.meetingId,
            participantName: meetingData.name,
            micEnabled: meetingData.micEnabled,
            webcamEnabled: meetingData.cameraEnabled
        )

        print("Meeting id ---->>>>>>", meetingData.meetingId, "\n token ------->>>>>>>", meetingData.token)

        // listener
        meeting?.addEventListener(self)

        // join
        meeting?.join()
    }

    // MARK: UICollectionViewDataSource

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        return 1
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        return participants.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: reuseIdentifier, for: indexPath) as! ParticipantViewCell

        // get participant
        let participant = participants[indexPath.row]

        // save indexPath
        indexPaths[participant.id] = indexPath

        // set
        cell.setParticipant(participant)

        // on menu tap
        cell.onMenuTapped = { [weak self]  peer in
            self?.showParticipantControlOptions(peer)
        }

        return cell
    }
}

// MARK: - MeetingEventListener

extension MeetingViewController: MeetingEventListener {
     func onQualityLimitation(type: VideoSDKRTC.QualityLimitationType, state: VideoSDKRTC.QualityLimitationState, timestamp: Int) {
        print("onQualityLimitation")
    }
    

    /// Meeting started
    func onMeetingJoined() {

        hasJoinedMeeting = true
        if isLeaving {
            NSLog("[HippoCall] meeting joined after it was closed -> leave again meeting=%@", meetingData.meetingId)
            hasRequestedLeave = false
            leaveAndReleaseMedia()
            return
        }
        startNoShowTimer()
        if shouldUnmuteAfterJoin {
            shouldUnmuteAfterJoin = false
            meeting?.unmuteMic()
        }

        // handle local participant on start
        guard let localParticipant = self.meeting?.localParticipant else { return }
        guard !participants.contains(where: { $0.id == localParticipant.id }) else { return }

        // add to list
        participants.append(localParticipant)

        // add event listener
        localParticipant.addEventListener(self)

        // show in ui
        addParticipantToGridView()

        // listen/subscribe for chat topic
//        meeting?.pubsub.subscribe(topic: CHAT_TOPIC, forListener: self)
        if #available(iOS 13.0, *) {
            Task {
                do {
                    try await meeting?.pubsub.subscribe(topic: CHAT_TOPIC, forListener: self)
                } catch {
                    print("[MeetingViewController] chat pubsub subscribe failed: \(error)")
                }
            }
        } else {
            // Fallback on earlier versions
        }
    }

    /// Meeting ended
    func onMeetingLeft() {
        cancelNoShowTimer()
        isLeaving = true
        stopHoldingAfterLeave()

        // remove listeners
        meeting?.localParticipant.removeEventListener(self)
        meeting?.removeEventListener(self)

        NSLog("[HippoCall] meeting left meeting=%@", meetingData.meetingId)
        finishMeeting()
        closeCallScreen()
    }

    func onMeetingStateChanged(meetingState: MeetingState) {
        NSLog("[HippoCall] meeting state=%@ meeting=%@ leaving=%@",
              meetingState.rawValue, meetingData.meetingId, "\(isLeaving)")
    }

    /// A new participant joined
    func onParticipantJoined(_ participant: Participant) {
        guard !participants.contains(where: { $0.id == participant.id }) else { return }
        if !participant.isLocal {
            cancelNoShowTimer()
        }

        // add new participant to list
        participants.append(participant)

        // add listener
        participant.addEventListener(self)

        // show in ui
        addParticipantToGridView()
        updateMiniPlayer()
    }
    
    /// A participant left from the meeting
    /// - Parameter participant: participant object
    func onParticipantLeft(_ participant: Participant) {
        
        // remove listener
        participant.removeEventListener(self)
        // The screen is closing: no grid updates on a view that is going away.
        guard !isLeaving else { return }
        if remoteVideoParticipantID == participant.id {
            remoteVideoTrack = nil
            remoteVideoParticipantID = nil
        }
        
        // find participant
        guard let index = self.participants.firstIndex(where: { $0.id == participant.id }) else {
            return
        }
        
        // remove participant from list
        participants.remove(at: index)
        // hide from ui
        removeParticipantFromGridView(at: index)
        updateMiniPlayer()
        if MeetingViewController.shouldEndAfterParticipantLeft(isOneToOneCall: isOneToOneCall, remainingParticipants: participants.count) {
            NSLog("[HippoCall] participant left (1:1=%@, remaining=%ld) -> end meeting", "\(isOneToOneCall)", participants.count)
            self.delegate?.userWillLeaveConference()
            closeMeeting()
        }

    }

    /// A 1:1 call ends as soon as the other person leaves, even when a stale
    /// participant from an earlier call is still counted in the same room.
    /// Other meetings end once only this user is left.
    static func shouldEndAfterParticipantLeft(isOneToOneCall: Bool, remainingParticipants: Int) -> Bool {
        return isOneToOneCall || remainingParticipants <= 1
    }

    /// A 1:1 call where only this user is in the room (the other side cancelled, or
    /// joined a different room) is left. Group meetings may wait for people.
    static func shouldLeaveEmptyMeeting(isOneToOneCall: Bool, participantCount: Int) -> Bool {
        return isOneToOneCall && participantCount <= 1
    }

    private func startNoShowTimer() {
        guard isOneToOneCall, noShowWorkItem == nil else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.noShowWorkItem = nil
            guard MeetingViewController.shouldLeaveEmptyMeeting(isOneToOneCall: self.isOneToOneCall,
                                                                participantCount: self.participants.count) else { return }
            NSLog("[HippoCall] nobody joined within %.0fs -> leave meeting muid=%@ meeting=%@",
                  MeetingViewController.noShowTimeout, JitsiCallManager.shared.activeCall?.uID ?? "", self.meetingData.meetingId)
            self.endMeeting()
        }
        noShowWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + MeetingViewController.noShowTimeout, execute: item)
    }

    private func stopHoldingAfterLeave() {
        MeetingViewController.meetingsBeingLeft.removeAll { $0 === self }
    }

    private func cancelNoShowTimer() {
        noShowWorkItem?.cancel()
        noShowWorkItem = nil
    }
    
    /// Called after recording starts
    func onRecordingStarted() {
        recordingStarted = true
        updateMenuButton()
        showAlert(title: "Recording Started", message: nil, autoDismiss: true)
    }

    /// Caled after recording stops
    func onRecordingStoppped() {
        print("meeting recording stopped")
        recordingStarted = false
        updateMenuButton()
    }

    /// Called after livestream starts
    func onLivestreamStarted() {
        liveStreamStarted = true
        updateMenuButton()
        showAlert(title: "Livestream Started", message: nil, autoDismiss: true)
    }

    /// Called after livestream stops
    func onLivestreamStopped() {
        print("livestream stopped")
        liveStreamStarted = false
        updateMenuButton()
    }

    /// Called when speaker is changed
    /// - Parameter participantId: participant id of the speaker, nil when no one is speaking.
    func onSpeakerChanged(participantId: String?) {

        // show indication for active speaker
        if let participant = participants.first(where: { $0.id == participantId }),
           let cell = cellForParticipant(participant) {

            cell.showActiveSpeakerIndicator(true)
        }

        // hide indication for others participants
        let otherParticipants = participants.filter { $0.id != participantId }
        for participant in otherParticipants {
            if let cell = cellForParticipant(participant) {
                cell.showActiveSpeakerIndicator(false)
            }
        }
    }

    /// Called when host requests to turn on the mic/audio
    func onMicRequested(participantId: String?, accept: @escaping () -> Void, reject: @escaping () -> Void) {
        let requesterName = participants.first(where: { $0.id == participantId })?.displayName ?? "Meeting host"

        let cancelAction = UIAlertAction(title: "Cancel", style: .cancel) { _ in
            reject()
        }
        let confirmAction = UIAlertAction(title: "Confirm", style: .default) { _ in
            accept()
        }
        showAlert(
            title: "Turn On Mic?",
            message: "\(requesterName) has requested to turn on the mic.",
            actions: [cancelAction, confirmAction])
    }

    /// Called when host requests to turn on the camera/video
    func onWebcamRequested(participantId: String?, accept: @escaping () -> Void, reject: @escaping () -> Void) {
        guard !meetingData.isAudioCall else {
            reject()
            return
        }
        let requesterName = participants.first(where: { $0.id == participantId })?.displayName ?? "Meeting host"

        let cancelAction = UIAlertAction(title: "Cancel", style: .cancel) { _ in
            reject()
        }
        let confirmAction = UIAlertAction(title: "Confirm", style: .default) { _ in
            accept()
        }

        showAlert(
            title: "Turn On Camera?",
            message: "\(requesterName) has requested to turn on the camera.",
            actions: [cancelAction, confirmAction])
    }
}

// MARK: - ParticipantEventListener

extension MeetingViewController: ParticipantEventListener {

    /// Participant has enabled mic, video or screenshare
    /// - Parameters:
    ///   - stream: enabled stream object
    ///   - participant: participant object
    func onStreamEnabled(_ stream: MediaStream, forParticipant participant: Participant) {

        if stream.kind == .share {
            // show screen share
            showScreenSharingView(true)
            screenSharingView.showMediastream(stream)
            return
        }

        // show stream in cell
        if let cell = self.cellForParticipant(participant) {
            cell.updateView(forStream: stream, enabled: true)
        }
        updateRemoteVideo(stream, participant: participant, enabled: true)

        if participant.isLocal {
            // turn on controls for local participant
            self.buttonControlsView.updateButtons(forStream: stream, enabled: true)
        }
    }

    /// Participant has disabled mic, video or screenshare
    /// - Parameters:
    ///   - stream: disabled stream object
    ///   - participant: participant object
    func onStreamDisabled(_ stream: MediaStream, forParticipant participant: Participant) {

        if stream.kind == .share {
            // hide screen share
            showScreenSharingView(false)
            screenSharingView.hideMediastream(stream)
            return
        }

        // hide stream in cell
        if let cell = self.cellForParticipant(participant) {
            cell.updateView(forStream: stream, enabled: false)
        }
        updateRemoteVideo(stream, participant: participant, enabled: false)

        if participant.isLocal {
            // turn off controls for local participant
            self.buttonControlsView.updateButtons(forStream: stream, enabled: false)
        }
    }
}

// MARK: - Chat

extension MeetingViewController {

    func openChat() {
        guard let meeting = meeting else { return }
        let chatViewController = ChatViewController(meeting: meeting, topic: CHAT_TOPIC, messages: chatMessages)
        navigationController?.pushViewController(chatViewController, animated: true)
    }
}

// MARK: - PubSubMessageListener

extension MeetingViewController: PubSubMessageListener {

    func onMessageReceived(_ message: PubSubMessage) {
        print("Message Received:= " + message.message)
        chatMessages.append(message)

        if let chatViewController = navigationController?.topViewController as? ChatViewController {
            chatViewController.showNewMessage(message)
        }else{
            buttonControlsView.unreadMessageView.isHidden = !isChatEnabled
        }
    }

    /// History persisted before this client subscribed (VideoSDKRTC 3.x).
    func onOldMessagesReceived(_ messages: [PubSubMessage], info: PubSubHistoryInfo) {
        let known = Set(chatMessages.map { $0.id })
        chatMessages = messages.filter { !known.contains($0.id) } + chatMessages
    }
}

// MARK: - Actions

private extension MeetingViewController {

    func setupActions() {

        // onMicTapped
        buttonControlsView.onMicTapped = { [weak self] on in
            if !on {
                self?.meeting?.unmuteMic()
            } else {
                self?.meeting?.muteMic()
            }
        }

        // onVideoTapped
        buttonControlsView.onVideoTapped = { [weak self] on in
            //            self.meeting?.pubsub.publish(topic: "CHAT", message: "How are you?", options: [:])

            if !on {
                self?.meeting?.enableWebcam()
                self?.isCameraOn = true
            } else {
                self?.meeting?.disableWebcam()
                self?.isCameraOn = false
            }
        }

        // onEndMeetingTapped
        buttonControlsView.onEndMeetingTapped = { [weak self] in
            self?.endMeeting()
        }

        // onCameraTapped
        buttonControlsView.onCameraTapped = { [weak self] position in
            guard let self = self else { return }
               
            if isCameraOn {
                self.meeting?.switchWebcam()
                // Keep the local preview un-mirrored regardless of camera:
                // flip for front (VideoSDK mirrors it), identity for back.
                if let local = self.meeting?.localParticipant,
                   let cell = self.cellForParticipant(local) {
                    cell.setLocalVideoFlipped(position == .front)
                }
            }else{
                self.showAlert(title: "", message: "Camera is off")
            }
        }

        /// Chat Button Tap
        buttonControlsView.onChatButtonTapped = { [weak self] in
            self?.openChat()
        }

        /// Menu tap
        buttonControlsView.onMenuButtonTapped = { [weak self] in
            guard let self = self else { return }
            var menuOptions: [MenuOption] = []
            menuOptions.append(!self.recordingStarted ? .startRecording : .stopRecording)
            menuOptions.append(!self.liveStreamStarted ? .startLivestream : .stopLivestream)

            self.showActionsheet(options: menuOptions, fromView: self.buttonControlsView.menuButton) { [weak self] option in
                switch option {
                case .startRecording:
                    self?.showAlertWithTextField(title: "Enter Webhook Url", value: recordingWebhookUrl) { [weak self] url in
                        guard let url = url, !url.isEmpty else { return }
                        self?.meeting?.startRecording(webhookUrl: url)
                    }
                case .stopRecording:
                    self?.stopRecording()

                case .startLivestream:
                    guard let vVc = VideoSdkStoryboard.instantiate("AddStreamOutputiewController", as: AddStreamOutputiewController.self) else { return }
                    self?.present(vVc, animated: true, completion: nil)

                case .stopLivestream:
                    self?.stopLivestream()

                default:
                    break
                }
            }
        }
    }

    func stopRecording() {
        meeting?.stopRecording()
    }

    func stopLivestream() {
        meeting?.stopLivestream()
    }

    func showParticipantControlOptions(_ participant: Participant) {
        guard let cell = cellForParticipant(participant) else { return }

        let menuOptions: [MenuOption] = meetingData.isAudioCall ? [.toggleMic, .remove] : [.toggleMic, .toggleWebcam, .remove]
        self.showActionsheet(options: menuOptions, fromView: cell.menuButton) { option in
            switch option {
            case .toggleMic:
                do {
                    if !cell.micEnabled {
                        try participant.enableMic()
                    } else {
                        try participant.disableMic()
                    }
                } catch {
                    self.showAlert(title: "Error", message: "Failed to toggle microphone: \(error)")
                }

            case .toggleWebcam:
                do {
                    if !cell.videoEnabled {
                        try participant.enableWebcam()
                    } else {
                        try participant.disableWebcam()
                    }
                } catch {
                    self.showAlert(title: "Error", message: "Failed to toggle webcam: \(error)")
                }

            case .remove:
                do {
                    try participant.remove()
                } catch {
                    self.showAlert(title: "Error", message: "Failed to remove participant: \(error)")
                }

            default:
                break
            }
        }
    }
}

// MARK: - CollectionViewLayout

private extension MeetingViewController {

    func updateCollectionViewLayout() {

        /*
         1: Single View (Self)
         2: One-to-One (Vertical Grid)
         3: One-to-Many (2 Horizontal + 1 Vertical)
         4: One-to-Many (2 Horizontal + 2 Vertical)
         */

        // inset
        let inset: CGFloat = 3
        // group
        if #available(iOS 13.0, *) {
            let group = getCollectionViewLayoutGroup(forCount: participants.count)

            let section = NSCollectionLayoutSection(group: group)
            section.contentInsets = NSDirectionalEdgeInsets(top: inset, leading: inset, bottom: inset, trailing: inset)

            let layout = UICollectionViewCompositionalLayout(section: section)

            // invalidate previous layout and set new one
            collectionView.collectionViewLayout.invalidateLayout()
            collectionView.setCollectionViewLayout(layout, animated: true)
        } else {
            // Fallback on earlier versions
        }

    }

    @available(iOS 13.0, *)
    func getCollectionViewLayoutGroup(forCount count: Int) -> NSCollectionLayoutGroup {
        let inset: CGFloat = 3
        switch count {
        case 1:
            // item
            let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(1))
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            item.contentInsets = NSDirectionalEdgeInsets(top: inset, leading: inset, bottom: inset, trailing: inset)

            // group
            let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(1))
            return NSCollectionLayoutGroup.vertical(layoutSize: groupSize, subitems: [item])

        case 2:
            let width: NSCollectionLayoutDimension = screenSharingView.isHidden ? .fractionalWidth(1) : .fractionalWidth(0.5)
            let height: NSCollectionLayoutDimension = screenSharingView.isHidden ? .fractionalHeight(0.5) : .fractionalHeight(1)

            // item
            let itemSize = NSCollectionLayoutSize(widthDimension: width, heightDimension: height)
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            item.contentInsets = NSDirectionalEdgeInsets(top: inset, leading: inset, bottom: inset, trailing: inset)

            // group
            let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(1))
            if screenSharingView.isHidden {
                return NSCollectionLayoutGroup.vertical(layoutSize: groupSize, subitems: [item])
            } else {
                return NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, subitems: [item])
            }

        case 3:
            if !screenSharingView.isHidden {
                return getDefaultCollectionViewLayoutGroup()
            }

            // item
            let smallItemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(0.5), heightDimension: .fractionalHeight(1))
            let smallItem = NSCollectionLayoutItem(layoutSize: smallItemSize)
            smallItem.contentInsets = NSDirectionalEdgeInsets(top: inset, leading: inset, bottom: inset, trailing: inset)

            // inner group
            let innerGroupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(0.5))
            let innerGroup = NSCollectionLayoutGroup.horizontal(layoutSize: innerGroupSize, subitems: [smallItem])

            // large item
            let largeItemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(0.5))
            let largeItem = NSCollectionLayoutItem(layoutSize: largeItemSize)
            largeItem.contentInsets = NSDirectionalEdgeInsets(top: inset, leading: inset, bottom: inset, trailing: inset)

            // group
            let outerGroupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(1))
            return NSCollectionLayoutGroup.vertical(layoutSize: outerGroupSize, subitems: [innerGroup, largeItem])

        default:
            return getDefaultCollectionViewLayoutGroup()
        }
    }

    @available(iOS 13.0, *)
    func getDefaultCollectionViewLayoutGroup() -> NSCollectionLayoutGroup {
        let inset: CGFloat = 3

        // item
        let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(0.5), heightDimension: .fractionalHeight(1))
        let item = NSCollectionLayoutItem(layoutSize: itemSize)
        item.contentInsets = NSDirectionalEdgeInsets(top: inset, leading: inset, bottom: inset, trailing: inset)

        // inner group
        let innerGroupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(0.5))
        let innerGroup = NSCollectionLayoutGroup.horizontal(layoutSize: innerGroupSize, subitems: [item])

        // group
        let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(1))
        return NSCollectionLayoutGroup.vertical(layoutSize: groupSize, subitems: [innerGroup, innerGroup])
    }
}

// MARK: - Helpers

private extension MeetingViewController {

    func setupUI() {
        // initially hide screensharing view
        screenSharingView.isHidden = true
        addMinimizeButton()
        isCameraOn = meetingData.cameraEnabled
        buttonsView.addSubview(buttonControlsView)
        buttonControlsView.frame = buttonsView.bounds
       
        buttonControlsView.menuButton.isHidden = false

        buttonControlsView.micEnabled = self.meetingData.micEnabled
        buttonControlsView.videoEnabled = self.meetingData.cameraEnabled
        applyCallTypeToControls()
        buttonControlsView.unreadMessageView.isHidden = !isChatEnabled
        buttonControlsView.chatButton.isHidden = !isChatEnabled
    }

    func updateMenuButton() {
        // show enabled when recording or livestream enabled
        buttonControlsView.menuButtonEnabled = (recordingStarted || liveStreamStarted)
    }

    func cellForParticipant(_ participant: Participant) -> ParticipantViewCell? {
        if let indexPath = self.indexPaths[participant.id],
           let cell = self.collectionView.cellForItem(at: indexPath) as? ParticipantViewCell {
            return cell
        }
        return nil
    }

    func addAudioChangeObserver() {
        guard audioRouteObserver == nil else { return }
        // change audio output to louder speaker
        audioRouteObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { notification in
            guard let info = notification.userInfo,
                  let value = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: value) else { return }
            switch reason {
            case .categoryChange: try? AVAudioSession.sharedInstance().overrideOutputAudioPort(.speaker)
            default: break
            }
        }
    }

    func addParticipantToGridView() {
        let index = participants.endIndex-1

        collectionView.performBatchUpdates {
            self.collectionView.insertItems(at: [IndexPath(item: index, section: 0)])
        } completion: { completed in
            self.updateCollectionViewLayout()
        }
    }

    func removeParticipantFromGridView(at index: Int) {
        guard isViewLoaded, collectionView != nil, collectionView.window != nil else {
            collectionView?.reloadData()
            return
        }
        collectionView.performBatchUpdates {
            self.collectionView.deleteItems(at: [IndexPath(item: index, section: 0)])
        } completion: { completed in
            self.updateCollectionViewLayout()
        }
    }

    func showScreenSharingView(_ show: Bool) {
        UIView.animate(withDuration: 0.5) {
            self.screenSharingView.isHidden = !show
        } completion: { completed in
            self.updateCollectionViewLayout()
        }
    }
}
