import Foundation

/// Individual read requests `SonyDeviceProtocolClient` can probe with.
/// Kept separable (rather than always firing both) so each one can be
/// tested in isolation against real hardware — see README "Protocolo Sony".
enum SonyProbeCommand {
    case battery
    case noiseCancellingStatus
    case equalizerStatus
}

/// Orchestrates a session against the Sony protocol: opens the RFCOMM
/// channel, sends an init handshake plus the requested read/write commands,
/// and logs every raw byte sent and received.
///
/// The point of the raw log isn't just debugging — since `SonyCommand`'s
/// exact opcodes are unverified for this hardware, the log is how a real
/// response gets compared against what we expected and the opcodes get
/// corrected.
///
/// The channel is deliberately kept open and reused between actions rather
/// than reconnected per action — see `runWithSession`, which is where most
/// of the per-action latency used to come from.
@MainActor
final class SonyDeviceProtocolClient: ObservableObject {
    @Published private(set) var connectionLog: [String] = []
    @Published private(set) var isConnected = false
    @Published private(set) var noiseCancellingMode: SonyNoiseCancellingMode?
    /// True while a connect/command sequence is in flight. UI should
    /// disable further taps while this is true — overlapping attempts
    /// were tearing each other's RFCOMM channel down mid-flight (each
    /// cold `connect()` closes any previously open channel) and neither
    /// one completed.
    @Published private(set) var isBusy = false
    /// The mode a `connectAndSetNoiseCancellingMode` call is currently
    /// working towards, set only when the request was actually accepted
    /// (i.e. `isBusy` was false at the time). This is the single source
    /// of truth for "which button is in flight" — UI must read this
    /// rather than track its own local "which button did I tap" state,
    /// because a tap that arrives while already busy is silently ignored
    /// (see `isBusy`) and a UI-local guess would show a spinner on a
    /// button whose request never actually happened.
    @Published private(set) var pendingNoiseCancellingMode: SonyNoiseCancellingMode?
    @Published private(set) var equalizer: SonyEqualizerState?
    /// Same rationale as `pendingNoiseCancellingMode`, for EQ writes.
    @Published private(set) var pendingEqualizerSlot: SonyEqualizerSlot?

    private let channel: SonyRFCOMMChannelConnecting
    private let interCommandDelayNanoseconds: UInt64
    private let idleDisconnectDelayNanoseconds: UInt64
    private let confirmationTimeoutNanoseconds: UInt64
    private let reusedSessionConfirmationTimeoutNanoseconds: UInt64
    private let probeSafetyNetTimeoutNanoseconds: UInt64
    private let replyPollIntervalNanoseconds: UInt64
    private var sequenceNumber: UInt8 = 0
    private var receiveBuffer: [UInt8] = []
    private var probeTask: Task<Void, Never>?
    /// Bumped on every new request so a stale auto-disconnect (scheduled
    /// by an *older* request) can recognize a newer one has since started
    /// and back off instead of closing its channel.
    private var connectionGeneration = 0
    /// Non-nil only while the channel is open *and* its init handshake has
    /// already completed, for that specific device. That's the condition
    /// for taking the fast path in `runWithSession`; anything that
    /// invalidates the channel must clear it.
    private var handshakenDevice: BluetoothDeviceInfo?
    /// Counts every frame received from the device. Only used as a
    /// monotonic "has it said anything since?" marker by
    /// `waitForDeviceReply` — the values themselves are meaningless.
    private var inboundFrameCount = 0
    /// Set only for a request that reused an existing session, to re-issue
    /// it cold if the device never confirms — see
    /// `scheduleGiveUpWaitingForConfirmation`.
    private var retryOnConfirmationTimeout: (() -> Void)?

    init(
        channel: SonyRFCOMMChannelConnecting,
        // Now a *ceiling*, not a fixed wait — `waitForDeviceReply` returns
        // as soon as the device actually answers, which is almost always
        // far sooner. Kept at the value that was soak-tested against real
        // hardware (2026-07-30, 8 consecutive ANC changes per candidate:
        // 400ms failed 1 in 4 with a hung connect, 800ms was 8/8 across two
        // runs) because it's still what a silent device falls back to.
        // Don't lower it without redoing that soak test — that number came
        // from real failures, twice.
        interCommandDelayNanoseconds: UInt64 = 800_000_000,
        // How long an idle session is kept open before being closed. The
        // channel used to be dropped ~2s after every command, which meant
        // every single action paid a full SDP query + RFCOMM open +
        // handshake again (see `runWithSession`). Holding it for a couple
        // of minutes covers a whole menu interaction — the user flipping
        // through ANC modes and EQ presets — at roughly one round trip
        // each, and still releases the channel long before the device
        // notices, instead of acking unrelated notifications forever (see
        // README "Protocolo Sony" — the `0xc9,0x01` field).
        idleDisconnectDelayNanoseconds: UInt64 = 120_000_000_000,
        confirmationTimeoutNanoseconds: UInt64 = 6_000_000_000,
        // Deliberately much shorter than the cold timeout: a reused
        // session has already proven the device is reachable, so silence
        // means the channel died rather than the device being slow, and
        // that case is recovered automatically (reconnect + retry) instead
        // of surfacing to the user. Waiting the full 6s before doing so
        // would make the recovery worse than the problem.
        reusedSessionConfirmationTimeoutNanoseconds: UInt64 = 2_500_000_000,
        // A probe's own commands aren't individually confirmed (see
        // connectAndProbe), so it needs its own, longer safety net rather
        // than reusing confirmationTimeoutNanoseconds — real hardware has
        // been observed stalling on a retransmit loop for 20+ seconds
        // before finally answering, and cutting that off early would just
        // recreate the "ANC/EQ never load" symptom this is meant to fix.
        probeSafetyNetTimeoutNanoseconds: UInt64 = 25_000_000_000
    ) {
        self.channel = channel
        self.interCommandDelayNanoseconds = interCommandDelayNanoseconds
        self.idleDisconnectDelayNanoseconds = idleDisconnectDelayNanoseconds
        self.confirmationTimeoutNanoseconds = confirmationTimeoutNanoseconds
        self.reusedSessionConfirmationTimeoutNanoseconds = reusedSessionConfirmationTimeoutNanoseconds
        self.probeSafetyNetTimeoutNanoseconds = probeSafetyNetTimeoutNanoseconds
        // Fine enough that the saved time is worth having, coarse enough
        // not to spin. Capped by the ceiling itself so a test configured
        // with a tiny delay doesn't sit through a full poll interval.
        self.replyPollIntervalNanoseconds = min(20_000_000, max(interCommandDelayNanoseconds, 1))
        channel.onDataReceived = { [weak self] bytes in
            self?.handleIncoming(bytes)
        }
        channel.onClosed = { [weak self] in
            // Deliberately does NOT clear isBusy/pendingMode/pendingSlot
            // here. A cold connect() closes whatever channel was already
            // open *before* opening a new one (see IOBluetoothSonyChannel),
            // so this can fire as a routine step of a request that is
            // still legitimately in flight. Clearing busy state here let
            // the UI (and a new tap) think the operation had finished
            // before it had, while the original request's own delayed
            // write was still pending; it then landed late, after a newer
            // request had already reconnected, sending a stale command
            // over what was by then a different session. This is exactly
            // what caused "needs 2-3 clicks" to persist even after the
            // ack/handshake fixes. Busy/pending state is released only by
            // an actual confirmation, a safety-net timeout, or an explicit
            // disconnect() — never by an incidental channel churn
            // mid-request.
            //
            // The session *is* invalidated, though: a closed channel can't
            // be reused, and treating it as reusable would send the next
            // command into nothing.
            self?.isConnected = false
            self?.handshakenDevice = nil
            self?.log("Canal cerrado")
        }
        channel.onLog = { [weak self] message in
            self?.log(message)
        }
    }

    /// Connects (or reuses an open session), sends the init handshake if
    /// needed, then sends `commands` in order. Defaults to both battery +
    /// ANC status, but callers can probe just one in isolation — useful
    /// when the device only seems to answer one request per session and
    /// it's unclear which reply belongs to which request.
    ///
    /// Returns the probe `Task` when it could be created synchronously
    /// (only relevant for tests using a fake channel whose `connect`
    /// completes inline) — production callers can ignore it, since the
    /// real RFCOMM channel completes asynchronously.
    @discardableResult
    func connectAndProbe(
        device: BluetoothDeviceInfo,
        commands: [SonyProbeCommand] = [.battery, .noiseCancellingStatus]
    ) -> Task<Void, Never>? {
        guard !isBusy else {
            log("Ignoring request — a connection/command is already in progress")
            return nil
        }
        isBusy = true
        connectionGeneration += 1
        let generation = connectionGeneration
        log("Sondeando \(device.name) (\(device.address))…")
        scheduleGiveUpOnProbe(generation: generation)

        return runWithSession(device: device, generation: generation, onConnectFailure: {}) { [weak self] in
            guard let self else { return }
            for (index, command) in commands.enumerated() {
                // The handshake gate in runWithSession already spaced out
                // the first command; the rest wait on the previous
                // request's answer instead of a fixed delay.
                if index > 0 {
                    await self.waitForDeviceReply(since: self.inboundFrameCount)
                }
                guard !Task.isCancelled else { return }
                switch command {
                case .battery:
                    self.requestBatteryLevel()
                case .noiseCancellingStatus:
                    self.requestNoiseCancellingStatus()
                case .equalizerStatus:
                    self.requestEqualizerStatus()
                }
            }
            self.isBusy = false
            // A probe's responses aren't awaited — unlike a SET we don't
            // know how long they'll take (competing notification traffic
            // has delayed EQ/ANC status responses by several seconds in
            // practice — see README "Protocolo Sony"), so the session is
            // left open for them and released by the idle timer.
            self.scheduleIdleDisconnect(generation: generation)
        }
    }

    /// Connects (or reuses an open session) and sets the noise-cancelling
    /// mode. Same synchronous-task caveat as `connectAndProbe`.
    @discardableResult
    func connectAndSetNoiseCancellingMode(
        device: BluetoothDeviceInfo,
        mode: SonyNoiseCancellingMode
    ) -> Task<Void, Never>? {
        performWrite(
            device: device,
            logMessage: "Poniendo ANC en \(mode) en \(device.name) (\(device.address))…",
            markPending: { [weak self] in self?.pendingNoiseCancellingMode = mode },
            clearPending: { [weak self] in self?.pendingNoiseCancellingMode = nil },
            isPending: { [weak self] in self?.pendingNoiseCancellingMode != nil },
            retryCold: { [weak self] in
                self?.connectAndSetNoiseCancellingMode(device: device, mode: mode)
            },
            body: { [weak self] in
                self?.setNoiseCancellingMode(mode)
                // isBusy/pendingNoiseCancellingMode are cleared when the
                // device's actual confirmation arrives (see
                // interpretIfNoiseCancellingUpdate), not here — clearing
                // them right after *sending* let the UI flash back to the
                // old mode before the real change landed, which invited a
                // second tap that raced the still-in-flight first one.
            }
        )
    }

    /// Connects, writes `bands` to `slot` (activating it), then explicitly
    /// re-reads the current state — mirroring exactly what the official app
    /// does (a write isn't followed by its own dedicated confirmation; the
    /// app verifies with a plain status GET afterwards, and so do we).
    ///
    /// Only for actual custom band edits (dragging a slider). To select a
    /// preset — including a factory one, or switching to a custom slot
    /// without touching its bands — use `connectAndSelectEqualizerSlot`
    /// instead. See `SonyCommand`'s doc comment for why these two must not
    /// be conflated: this one landing a factory preset's own curve here
    /// "worked" (the bands audibly applied) but the device then reports
    /// the active slot as Manual, not the intended preset.
    @discardableResult
    func connectAndSetEqualizer(
        device: BluetoothDeviceInfo,
        slot: SonyEqualizerSlot,
        bands: SonyEqualizerBands
    ) -> Task<Void, Never>? {
        connectAndWriteEqualizer(
            device: device,
            slot: slot,
            retryCold: { [weak self] in
                self?.connectAndSetEqualizer(device: device, slot: slot, bands: bands)
            },
            write: { [weak self] in self?.setEqualizer(slot: slot, bands: bands) }
        )
    }

    /// Connects and selects/activates `slot` without touching its bands —
    /// this is what the real app sends for every preset pick (factory
    /// presets included). Use this from the preset picker; reserve
    /// `connectAndSetEqualizer` for live slider edits.
    @discardableResult
    func connectAndSelectEqualizerSlot(
        device: BluetoothDeviceInfo,
        slot: SonyEqualizerSlot
    ) -> Task<Void, Never>? {
        connectAndWriteEqualizer(
            device: device,
            slot: slot,
            retryCold: { [weak self] in
                self?.connectAndSelectEqualizerSlot(device: device, slot: slot)
            },
            write: { [weak self] in self?.selectEqualizerSlot(slot) }
        )
    }

    private func connectAndWriteEqualizer(
        device: BluetoothDeviceInfo,
        slot: SonyEqualizerSlot,
        retryCold: @escaping () -> Void,
        write: @escaping () -> Void
    ) -> Task<Void, Never>? {
        performWrite(
            device: device,
            logMessage: "Poniendo EQ en \(slot.displayName) en \(device.name) (\(device.address))…",
            markPending: { [weak self] in self?.pendingEqualizerSlot = slot },
            clearPending: { [weak self] in self?.pendingEqualizerSlot = nil },
            isPending: { [weak self] in self?.pendingEqualizerSlot != nil },
            retryCold: retryCold,
            body: { [weak self] in
                guard let self else { return }
                write()
                // The device sends no dedicated set-response for this
                // field, so the status GET below is what confirms the
                // write. Wait for the device to react to the write first
                // rather than firing the GET blindly after a fixed delay.
                await self.waitForDeviceReply(since: self.inboundFrameCount)
                guard !Task.isCancelled else { return }
                self.requestEqualizerStatus()
                // Same rationale as the ANC flow: isBusy/pendingEqualizerSlot
                // clear on the device's actual confirmation, not here.
            }
        )
    }

    /// Shared skeleton for the two write flows (ANC / EQ): claim `isBusy`,
    /// mark what's pending, arm the safety net, then run `body` on a live
    /// session. The pending state differs between them, so it's passed in
    /// as closures rather than duplicating the whole flow twice.
    @discardableResult
    private func performWrite(
        device: BluetoothDeviceInfo,
        logMessage: String,
        markPending: () -> Void,
        clearPending: @escaping () -> Void,
        isPending: @escaping () -> Bool,
        retryCold: @escaping () -> Void,
        body: @escaping () async -> Void
    ) -> Task<Void, Never>? {
        guard !isBusy else {
            log("Ignoring request — a connection/command is already in progress")
            return nil
        }
        isBusy = true
        markPending()
        connectionGeneration += 1
        let generation = connectionGeneration
        log(logMessage)

        // Decided up front (rather than read back from runWithSession)
        // because the safety net below has to be armed *before* connecting,
        // and how long it should wait depends on which path we take.
        let reusingSession = canReuseSession(with: device)
        retryOnConfirmationTimeout = reusingSession ? retryCold : nil
        // Scheduled *before* connect() — if the underlying RFCOMM
        // connect/SDP query itself hangs and its completion never fires
        // (observed against real hardware), this used to be the only thing
        // that would ever clear isBusy, and it was scheduled from *inside*
        // that completion, so it never ran either. That left the UI
        // permanently stuck on a spinner with no recovery short of quitting
        // the app. Scheduling it up front guarantees a bound regardless of
        // where things get stuck downstream.
        scheduleGiveUpWaitingForConfirmation(
            generation: generation,
            timeoutNanoseconds: reusingSession
                ? reusedSessionConfirmationTimeoutNanoseconds
                : confirmationTimeoutNanoseconds,
            isPending: isPending,
            clearPending: clearPending
        )

        return runWithSession(
            device: device,
            generation: generation,
            onConnectFailure: clearPending,
            body: body
        )
    }

    /// A session can only be reused if the channel is open *and* already
    /// handshaken with this exact device.
    private func canReuseSession(with device: BluetoothDeviceInfo) -> Bool {
        isConnected && handshakenDevice == device
    }

    /// Runs `body` against a live, handshaken session to `device`.
    ///
    /// Reuses an already-open session when there is one: no SDP query, no
    /// RFCOMM open, no handshake, no settle delay. That fast path is the
    /// single biggest win available here — every action used to open a
    /// brand new connection, so each one paid the full ~1.5s
    /// connect-handshake-settle sequence even when the previous action had
    /// finished half a second earlier. Flipping between ANC modes or EQ
    /// presets with the menu open is the common case, and on a warm session
    /// it costs about one round trip.
    ///
    /// Returns the task when it could be created synchronously (see the
    /// public methods' doc comments).
    private func runWithSession(
        device: BluetoothDeviceInfo,
        generation: Int,
        onConnectFailure: @escaping () -> Void,
        body: @escaping () async -> Void
    ) -> Task<Void, Never>? {
        if canReuseSession(with: device) {
            log("Reutilizando el canal ya abierto — sin SDP ni handshake")
            let task = Task { await body() }
            probeTask = task
            return task
        }

        // Session-scoped state, reset only where a *new* channel is
        // actually opened. It deliberately isn't reset per request any
        // more: several requests now share one channel, and restarting the
        // sequence toggle mid-session would desync it from the device (see
        // `nextSequenceNumber`), while dropping the receive buffer could
        // truncate a frame still being reassembled. On a genuinely new
        // channel both must be cleared, so a previous session's leftover
        // partial frame (process killed, channel dropped mid-frame) can't
        // corrupt the first decode of this one.
        sequenceNumber = 0
        receiveBuffer = []

        var capturedTask: Task<Void, Never>?
        channel.connect(to: device) { [weak self] success in
            guard let self else { return }
            // The give-up timer may have already fired and a newer request
            // started by the time this (possibly slow/hung) connect finally
            // completes — don't act on stale state.
            guard self.connectionGeneration == generation else { return }
            self.isConnected = success
            self.log(success ? "Canal RFCOMM abierto" : "No se pudo abrir el canal RFCOMM")
            guard success else {
                self.handshakenDevice = nil
                self.isBusy = false
                onConnectFailure()
                return
            }

            let framesBeforeHandshake = self.inboundFrameCount
            self.sendInitHandshake()
            let task = Task { [weak self] in
                guard let self else { return }
                await self.waitForDeviceReply(since: framesBeforeHandshake)
                guard !Task.isCancelled else { return }
                self.handshakenDevice = device
                await body()
            }
            self.probeTask = task
            capturedTask = task
        }
        return capturedTask
    }

    /// Waits until the device sends *something* back, capped at
    /// `interCommandDelayNanoseconds`.
    ///
    /// This replaces the unconditional sleep that used to precede every
    /// command. That delay was tuned against real hardware, but it was
    /// tuned as a blind wait — what it actually compensates for is the
    /// device not having caught up with the handshake (or the previous
    /// frame) yet. Waiting for evidence that it has, in the form of any
    /// inbound frame, is strictly safer than simply shortening the blind
    /// wait, and normally finishes far sooner; the original delay stays as
    /// the ceiling for a device that says nothing at all.
    private func waitForDeviceReply(since frameCount: Int) async {
        var elapsed: UInt64 = 0
        while elapsed < interCommandDelayNanoseconds {
            if inboundFrameCount > frameCount { return }
            try? await Task.sleep(nanoseconds: replyPollIntervalNanoseconds)
            guard !Task.isCancelled else { return }
            elapsed += replyPollIntervalNanoseconds
        }
    }

    /// Safety net for `connectAndProbe`: unlike a SET, its commands aren't
    /// individually confirmed, so nothing else guarantees `isBusy` clears
    /// if its task never reaches the end of its command loop (e.g. gets
    /// cancelled by something external). Without this, a stuck `isBusy`
    /// would silently block every future connect/probe/set attempt —
    /// which would look exactly like "ANC/EQ never load after turning the
    /// headphones on".
    private func scheduleGiveUpOnProbe(generation: Int) {
        Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: self.probeSafetyNetTimeoutNanoseconds)
            guard self.connectionGeneration == generation, self.isBusy else { return }
            self.log("Sondeo sin terminar tras varios segundos — liberando el control")
            self.isBusy = false
        }
    }

    /// Safety net: if the device never confirms a write (dropped packet,
    /// notification flood delaying it indefinitely, the RFCOMM connect
    /// itself hanging before it even gets that far, etc.), don't leave the
    /// UI stuck disabled forever. Must be armed *before* `channel.connect()`
    /// is even called (see call site) so a hang anywhere downstream — not
    /// just "device didn't confirm" — is still bounded.
    private func scheduleGiveUpWaitingForConfirmation(
        generation: Int,
        timeoutNanoseconds: UInt64,
        isPending: @escaping () -> Bool,
        clearPending: @escaping () -> Void
    ) {
        Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: timeoutNanoseconds)
            guard self.connectionGeneration == generation, isPending() else { return }
            self.isBusy = false
            clearPending()

            // Silence on a *reused* session is the one new failure mode
            // that keeping the channel open introduces: an RFCOMM channel
            // can die without `rfcommChannelClosed` ever firing, so it
            // still looks live while quietly swallowing everything written
            // to it. The user shouldn't have to discover that by tapping
            // again and wondering why nothing happened — drop the session
            // and re-issue the same request cold, once. (Only once: the
            // retry runs with no session to reuse, so it arms the plain
            // cold timeout and can't loop.)
            if let retry = self.retryOnConfirmationTimeout {
                self.retryOnConfirmationTimeout = nil
                self.log("Reused session got no response — reconnecting and retrying")
                self.dropSession()
                retry()
                return
            }

            self.log("No confirmation from the headphones after several seconds — releasing control")
            self.scheduleIdleDisconnect(generation: generation)
        }
    }

    /// Closes the RFCOMM channel once it has gone unused for a while,
    /// unless a newer request has since started (checked via `generation`,
    /// which every request bumps — so a newer request implicitly cancels
    /// this and schedules its own). Without it the channel would stay open
    /// indefinitely just receiving and acking unrelated device
    /// notifications (see docs/PROTOCOL.md "Sony protocol" — the `0xc9,0x01` field).
    private func scheduleIdleDisconnect(generation: Int) {
        Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: self.idleDisconnectDelayNanoseconds)
            guard self.connectionGeneration == generation else { return }
            self.log("Idle session — closing the channel")
            self.disconnect()
        }
    }

    /// Tears down the channel and forgets the session, without touching
    /// busy/pending state — used when a request is about to be retried and
    /// still legitimately owns that state.
    private func dropSession() {
        probeTask?.cancel()
        probeTask = nil
        channel.disconnect()
        isConnected = false
        handshakenDevice = nil
    }

    func disconnect() {
        dropSession()
        isBusy = false
        pendingNoiseCancellingMode = nil
        pendingEqualizerSlot = nil
        retryOnConfirmationTimeout = nil
    }

    func requestBatteryLevel() {
        send(dataType: SonyCommand.commandDataType, payload: SonyCommand.batteryLevelRequestPayload)
    }

    func requestNoiseCancellingStatus() {
        send(dataType: SonyCommand.commandDataType, payload: SonyCommand.noiseCancellingStatusRequestPayload)
    }

    func setNoiseCancellingMode(_ mode: SonyNoiseCancellingMode) {
        send(dataType: SonyCommand.commandDataType, payload: SonyCommand.setNoiseCancellingModePayload(mode))
    }

    func requestEqualizerStatus() {
        send(dataType: SonyCommand.commandDataType, payload: SonyCommand.equalizerStatusRequestPayload)
    }

    func setEqualizer(slot: SonyEqualizerSlot, bands: SonyEqualizerBands) {
        send(dataType: SonyCommand.commandDataType, payload: SonyCommand.setEqualizerPayload(slot: slot, bands: bands))
    }

    func selectEqualizerSlot(_ slot: SonyEqualizerSlot) {
        send(dataType: SonyCommand.commandDataType, payload: SonyCommand.selectEqualizerSlotPayload(slot: slot))
    }

    /// Mirrors the real app's connect preamble byte-for-byte (see
    /// `SonyCommand.connectRequestPayload`/`deviceInfoRequestPayload`):
    /// the raw init frame, then a `00 00` connect request, then a `02 00`
    /// device-info/MAC query. This turned out to matter, not just be
    /// cargo-culting — without the last two steps the EQ field (`0x56`)
    /// never replied at all, even though ANC did.
    private func sendInitHandshake() {
        send(dataType: SonyCommand.initDataType, payload: [])
        send(dataType: SonyCommand.commandDataType, payload: SonyCommand.connectRequestPayload)
        send(dataType: SonyCommand.commandDataType, payload: SonyCommand.deviceInfoRequestPayload)
    }

    private func send(dataType: UInt8, payload: [UInt8]) {
        let packet = SonyPacket(dataType: dataType, sequenceNumber: nextSequenceNumber(), payload: payload)
        let bytes = SonyPacketCodec.encode(packet)
        log("→ \(hex(bytes))")
        channel.send(bytes)
    }

    /// The real protocol uses a single alternating toggle bit, not a
    /// monotonically incrementing counter — confirmed against real packet
    /// captures, where every sent frame's sequence number is either 0 or 1,
    /// never higher. Incrementing past 1 (as an earlier version of this
    /// code did) left the device unable to recognize our requests once the
    /// third command in a session was sent — it just kept retransmitting
    /// its last unacked reply forever, which is why EQ (typically probed
    /// after init + ANC) never got a response even though ANC alone did.
    ///
    /// The toggle is per *channel*, not per request: it is only reset where
    /// a new channel is opened (see `runWithSession`).
    private func nextSequenceNumber() -> UInt8 {
        defer { sequenceNumber = sequenceNumber == 0 ? 1 : 0 }
        return sequenceNumber
    }

    private func handleIncoming(_ bytes: [UInt8]) {
        receiveBuffer.append(contentsOf: bytes)
        while let frame = extractFrame() {
            inboundFrameCount += 1
            log("← \(hex(frame))")
            if let packet = SonyPacketCodec.decode(frame) {
                log("  dataType=0x\(String(format: "%02x", packet.dataType)) seq=\(packet.sequenceNumber) payload=\(hex(packet.payload))")
                // The device retransmits unacknowledged packets — confirmed
                // against real hardware (2026-07-29). Ack anything that
                // isn't itself an ack, echoing its sequence number.
                if packet.dataType != SonyCommand.ackDataType {
                    sendAck(for: packet)
                }
                interpretIfNoiseCancellingUpdate(packet)
                interpretIfEqualizerUpdate(packet)
            } else {
                log("  (could not decode as SonyPacket — checksum/size mismatch)")
            }
        }
    }

    /// Recognizes noise-cancelling get/set responses (opcode 0x67/0x69 for
    /// field 0x17) and updates `noiseCancellingMode` when the value decodes
    /// cleanly. See `SonyCommand` for the confirmed byte layout.
    private func interpretIfNoiseCancellingUpdate(_ packet: SonyPacket) {
        guard packet.dataType == SonyCommand.commandDataType,
              packet.payload.count > 2,
              packet.payload[1] == SonyCommand.noiseCancellingFieldID,
              packet.payload[0] == SonyCommand.noiseCancellingGetResponseOpcode
                || packet.payload[0] == SonyCommand.noiseCancellingSetResponseOpcode
        else { return }

        let value = Array(packet.payload[2...])
        guard let mode = SonyCommand.decodeNoiseCancellingMode(from: value) else {
            log("  (valor de ANC no reconocido: \(hex(value)))")
            return
        }
        noiseCancellingMode = mode
        log("  → Modo ANC: \(mode)")

        // This is the real confirmation a pending SET was waiting for —
        // only the set-response opcode counts (not a get-response, which
        // could be an unrelated spontaneous notification arriving while a
        // change is in flight).
        if pendingNoiseCancellingMode != nil, packet.payload[0] == SonyCommand.noiseCancellingSetResponseOpcode {
            finishPendingWrite()
        }
    }

    /// Recognizes equalizer status responses (opcode 0x57 for the
    /// parameterless "what's active" get, or 0x59 for a preset preview) and
    /// updates `equalizer` when the value decodes cleanly. Only 0x57 counts
    /// as confirmation for a pending write — see `connectAndSetEqualizer`,
    /// which explicitly follows its write with a 0x56 status request rather
    /// than relying on a dedicated set-response (the device doesn't send
    /// one for this field — confirmed against a real capture, see README
    /// "Protocolo Sony").
    private func interpretIfEqualizerUpdate(_ packet: SonyPacket) {
        guard packet.dataType == SonyCommand.commandDataType,
              !packet.payload.isEmpty,
              packet.payload[0] == SonyCommand.equalizerGetResponseOpcode
                || packet.payload[0] == SonyCommand.equalizerSetResponseOpcode
        else { return }

        guard let state = SonyCommand.decodeEqualizerState(from: packet.payload) else {
            log("  (valor de EQ no reconocido: \(hex(packet.payload)))")
            return
        }
        equalizer = state
        log("  → EQ: \(state.slot.displayName) \(state.bands.values)")

        if pendingEqualizerSlot != nil, packet.payload[0] == SonyCommand.equalizerGetResponseOpcode {
            finishPendingWrite()
        }
    }

    /// Releases the UI once the device has confirmed a write, and starts
    /// the idle countdown. The session itself stays open — that's what
    /// makes the *next* action fast.
    private func finishPendingWrite() {
        isBusy = false
        pendingNoiseCancellingMode = nil
        pendingEqualizerSlot = nil
        retryOnConfirmationTimeout = nil
        scheduleIdleDisconnect(generation: connectionGeneration)
    }

    /// Acks with the *toggled* sequence bit, not an echo of the packet
    /// being acked — verified across 163 request/ack pairs in a real
    /// capture (only 4 coincidental echo-matches, which is noise; a
    /// dataType=0x0c seq=0 packet is acked with seq=1 and vice versa,
    /// consistently). Getting this backwards (as an earlier version of
    /// this code did, echoing the seq) means the device never sees a
    /// valid ack: it stalls retransmitting the same packet instead of
    /// moving on, which is what caused the multi-second-to-tens-of-seconds
    /// delays before ANC/EQ ever responded, and very likely the "needs
    /// several clicks" symptom too (the SET's own ack never lands, so the
    /// device is still mid-retransmit when the next tap's connect/write
    /// comes in).
    private func sendAck(for packet: SonyPacket) {
        let ackSequenceNumber: UInt8 = packet.sequenceNumber == 0 ? 1 : 0
        let ackPacket = SonyPacket(dataType: SonyCommand.ackDataType, sequenceNumber: ackSequenceNumber, payload: [])
        let bytes = SonyPacketCodec.encode(ackPacket)
        log("→ ACK \(hex(bytes))")
        channel.send(bytes)
    }

    /// Pulls one complete `start...end` frame out of the receive buffer, if
    /// present. Safe because a correctly-escaped stream never contains an
    /// unescaped start/end byte except at true frame boundaries.
    private func extractFrame() -> [UInt8]? {
        guard let startIndex = receiveBuffer.firstIndex(of: SonyPacketCodec.startByte) else {
            receiveBuffer.removeAll()
            return nil
        }
        if startIndex > receiveBuffer.startIndex {
            receiveBuffer.removeSubrange(receiveBuffer.startIndex..<startIndex)
        }
        guard let endIndex = receiveBuffer.dropFirst().firstIndex(of: SonyPacketCodec.endByte) else {
            return nil
        }

        let frame = Array(receiveBuffer[receiveBuffer.startIndex...endIndex])
        receiveBuffer.removeSubrange(receiveBuffer.startIndex...endIndex)
        return frame
    }

    private func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined(separator: " ")
    }

    private func log(_ message: String) {
        connectionLog.append(message)
        if connectionLog.count > 200 {
            connectionLog.removeFirst(connectionLog.count - 200)
        }
        print("[SonyProtocol] \(message)")
    }
}
