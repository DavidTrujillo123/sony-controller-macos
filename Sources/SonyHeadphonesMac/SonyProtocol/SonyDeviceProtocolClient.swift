import Foundation

/// Individual read requests `SonyDeviceProtocolClient` can probe with.
/// Kept separable (rather than always firing both) so each one can be
/// tested in isolation against real hardware — see README "Protocolo Sony".
enum SonyProbeCommand {
    case battery
    case noiseCancellingStatus
    case equalizerStatus
}

/// Orchestrates a probe session against the Sony protocol: opens the
/// RFCOMM channel, sends an init handshake plus best-effort battery/ANC
/// read requests, and logs every raw byte sent and received.
///
/// The point of the raw log isn't just debugging — since `SonyCommand`'s
/// exact opcodes are unverified for this hardware, the log is how a real
/// response gets compared against what we expected and the opcodes get
/// corrected.
@MainActor
final class SonyDeviceProtocolClient: ObservableObject {
    @Published private(set) var connectionLog: [String] = []
    @Published private(set) var isConnected = false
    @Published private(set) var noiseCancellingMode: SonyNoiseCancellingMode?
    /// True while a connect/command sequence is in flight. UI should
    /// disable further taps while this is true — overlapping attempts
    /// were tearing each other's RFCOMM channel down mid-flight (each
    /// `connect()` closes any previously open channel) and neither one
    /// completed.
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
    private let postCommandDisconnectDelayNanoseconds: UInt64
    private let confirmationTimeoutNanoseconds: UInt64
    private let probeSafetyNetTimeoutNanoseconds: UInt64
    private var sequenceNumber: UInt8 = 0
    private var receiveBuffer: [UInt8] = []
    private var probeTask: Task<Void, Never>?
    /// Bumped on every new connect attempt so a stale auto-disconnect
    /// (scheduled by an *older* attempt) can recognize a newer one has
    /// since started and back off instead of closing it.
    private var connectionGeneration = 0

    init(
        channel: SonyRFCOMMChannelConnecting,
        // Retuned 2026-07-30. The 2026-07-29 failure at 400ms predates the
        // ack-toggle-bit fix and the connect handshake preamble, both of
        // which were the real cause of that stall — worth retrying once
        // those landed. Timed a real probe with timestamped logs:
        // SDP+RFCOMM+handshake+2 round trips is under 900ms total, so at
        // 1.5s this delay alone was ~2/3 of the ~3s users felt per action.
        // Retested empirically against real hardware, 8 consecutive ANC
        // changes (off/ambient/noiseCancelling cycles via
        // --anc-cycle-test) at each candidate value:
        //   400ms: 1/4 failed on first try (connect hung, safety-net
        //          timeout had to recover it) — too aggressive.
        //   800ms: 8/8 succeeded on first try across two full runs.
        // 800ms roughly halves the ~2.3-3s an action used to take down to
        // ~1.5-1.6s. Don't drop below this without the same kind of
        // soak-testing — this number came from real failures, twice now.
        interCommandDelayNanoseconds: UInt64 = 800_000_000,
        postCommandDisconnectDelayNanoseconds: UInt64 = 2_000_000_000,
        confirmationTimeoutNanoseconds: UInt64 = 6_000_000_000,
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
        self.postCommandDisconnectDelayNanoseconds = postCommandDisconnectDelayNanoseconds
        self.confirmationTimeoutNanoseconds = confirmationTimeoutNanoseconds
        self.probeSafetyNetTimeoutNanoseconds = probeSafetyNetTimeoutNanoseconds
        channel.onDataReceived = { [weak self] bytes in
            self?.handleIncoming(bytes)
        }
        channel.onClosed = { [weak self] in
            // Deliberately does NOT clear isBusy/pendingMode/pendingSlot
            // here. Every connect() closes whatever channel was already
            // open *before* opening a new one (see IOBluetoothSonyChannel),
            // so this fires as a routine step of every single request
            // after the first — including the request's own — while that
            // same request is still legitimately in flight. Clearing busy
            // state here let the UI (and a new tap) think the operation
            // had finished before it had, while the original request's own
            // delayed write was still pending; it then landed late, after
            // a newer request had already reconnected, sending a stale
            // command over what was by then a different session. This is
            // exactly what caused "needs 2-3 clicks" to persist even after
            // the ack/handshake fixes. Busy/pending state is released only
            // by an actual confirmation, the confirmation-timeout safety
            // net, or an explicit disconnect() — never by an incidental
            // channel churn mid-request.
            self?.isConnected = false
            self?.log("Canal cerrado")
        }
        channel.onLog = { [weak self] message in
            self?.log(message)
        }
    }

    /// Connects, sends the init handshake, then sends `commands` in order
    /// with a delay between each. Defaults to both battery + ANC status,
    /// but callers can probe just one in isolation — useful when the
    /// device only seems to answer one request per session and it's
    /// unclear which reply belongs to which request.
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
            log("Ignorando solicitud — ya hay una conexión/comando en curso")
            return nil
        }
        sequenceNumber = 0
        // Also reset per-connection — a previous session's leftover partial
        // frame (e.g. the process was killed or the channel dropped
        // mid-frame) must not linger and corrupt the next session's first
        // decode. This is the same class of bug as the sequence-number and
        // RFCOMM-channel-leak fixes above: session-scoped state that wasn't
        // actually being reset per session.
        receiveBuffer = []
        isBusy = true
        connectionGeneration += 1
        let generation = connectionGeneration
        log("Conectando a \(device.name) (\(device.address))…")
        scheduleGiveUpOnProbe(generation: generation)

        var capturedTask: Task<Void, Never>?
        channel.connect(to: device) { [weak self] success in
            guard let self else { return }
            guard self.connectionGeneration == generation else { return }
            self.isConnected = success
            self.log(success ? "Canal RFCOMM abierto" : "No se pudo abrir el canal RFCOMM")
            guard success else {
                self.isBusy = false
                return
            }

            self.sendInitHandshake()
            let task = Task { [weak self] in
                guard let self else { return }
                for command in commands {
                    try? await Task.sleep(nanoseconds: self.interCommandDelayNanoseconds)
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
                // Deliberately no auto-disconnect here: unlike a SET, a
                // probe's responses aren't awaited, so we don't know how
                // long they'll take (competing notification traffic has
                // delayed EQ/ANC status responses by several seconds in
                // practice — see README "Protocolo Sony"). Closing on a
                // fixed timer risked disconnecting before a slow response
                // ever arrived. The channel is closed by the next real
                // action (`connect()` always tears down any existing
                // channel first) or when the device disconnects.
            }
            self.probeTask = task
            capturedTask = task
        }
        return capturedTask
    }

    /// Connects, sends the init handshake, then sets the noise-cancelling
    /// mode. Same synchronous-task caveat as `connectAndProbe`.
    @discardableResult
    func connectAndSetNoiseCancellingMode(
        device: BluetoothDeviceInfo,
        mode: SonyNoiseCancellingMode
    ) -> Task<Void, Never>? {
        guard !isBusy else {
            log("Ignorando solicitud — ya hay una conexión/comando en curso")
            return nil
        }
        sequenceNumber = 0
        // Also reset per-connection — a previous session's leftover partial
        // frame (e.g. the process was killed or the channel dropped
        // mid-frame) must not linger and corrupt the next session's first
        // decode. This is the same class of bug as the sequence-number and
        // RFCOMM-channel-leak fixes above: session-scoped state that wasn't
        // actually being reset per session.
        receiveBuffer = []
        isBusy = true
        pendingNoiseCancellingMode = mode
        connectionGeneration += 1
        let generation = connectionGeneration
        log("Conectando a \(device.name) (\(device.address)) para poner ANC en \(mode)…")
        // Scheduled *before* connect() — if the underlying RFCOMM
        // connect/SDP query itself hangs and its completion never fires
        // (observed against real hardware), this used to be the only
        // thing that would ever clear isBusy, and it was scheduled from
        // *inside* that completion, so it never ran either. That left the
        // UI permanently stuck on a spinner with no recovery short of
        // quitting the app. Scheduling it up front guarantees a bound
        // regardless of where things get stuck downstream.
        scheduleGiveUpWaitingForConfirmation(generation: generation)

        var capturedTask: Task<Void, Never>?
        channel.connect(to: device) { [weak self] success in
            guard let self else { return }
            // The give-up timer above may have already fired and a newer
            // request started by the time this (possibly slow/hung)
            // connect finally completes — don't act on stale state.
            guard self.connectionGeneration == generation else { return }
            self.isConnected = success
            self.log(success ? "Canal RFCOMM abierto" : "No se pudo abrir el canal RFCOMM")
            guard success else {
                self.isBusy = false
                self.pendingNoiseCancellingMode = nil
                return
            }

            self.sendInitHandshake()
            let task = Task { [weak self] in
                guard let self else { return }
                try? await Task.sleep(nanoseconds: self.interCommandDelayNanoseconds)
                guard !Task.isCancelled else { return }
                self.setNoiseCancellingMode(mode)
                // isBusy/pendingNoiseCancellingMode are cleared when the
                // device's actual confirmation arrives (see
                // interpretIfNoiseCancellingUpdate), not here — clearing
                // them right after *sending* let the UI flash back to the
                // old mode before the real change landed, which invited a
                // second tap that raced the still-in-flight first one.
            }
            self.probeTask = task
            capturedTask = task
        }
        return capturedTask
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

    /// Safety net: if the device never confirms an ANC SET (dropped
    /// packet, notification flood delaying it indefinitely, the RFCOMM
    /// connect itself hanging before it even gets that far, etc.), don't
    /// leave the UI stuck disabled forever — give up after a while and let
    /// the user try again. Must be scheduled *before* `channel.connect()`
    /// is even called (see call site) so a hang anywhere downstream — not
    /// just "device didn't confirm" — is still bounded.
    private func scheduleGiveUpWaitingForConfirmation(generation: Int) {
        Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: self.confirmationTimeoutNanoseconds)
            guard self.connectionGeneration == generation, self.pendingNoiseCancellingMode != nil else { return }
            self.log("Sin confirmación del audífono tras varios segundos — liberando el control")
            self.isBusy = false
            self.pendingNoiseCancellingMode = nil
            self.scheduleAutoDisconnect(generation: generation)
        }
    }

    /// Connects, sends the init handshake, writes `bands` to `slot`
    /// (activating it), then explicitly re-reads the current state —
    /// mirroring exactly what the official app does (a write isn't
    /// followed by its own dedicated confirmation; the app verifies with a
    /// plain status GET afterwards, and so do we).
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
        connectAndWriteEqualizer(device: device, slot: slot) { [weak self] in
            self?.setEqualizer(slot: slot, bands: bands)
        }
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
        connectAndWriteEqualizer(device: device, slot: slot) { [weak self] in
            self?.selectEqualizerSlot(slot)
        }
    }

    private func connectAndWriteEqualizer(
        device: BluetoothDeviceInfo,
        slot: SonyEqualizerSlot,
        write: @escaping () -> Void
    ) -> Task<Void, Never>? {
        guard !isBusy else {
            log("Ignorando solicitud — ya hay una conexión/comando en curso")
            return nil
        }
        sequenceNumber = 0
        // Also reset per-connection — a previous session's leftover partial
        // frame (e.g. the process was killed or the channel dropped
        // mid-frame) must not linger and corrupt the next session's first
        // decode. This is the same class of bug as the sequence-number and
        // RFCOMM-channel-leak fixes above: session-scoped state that wasn't
        // actually being reset per session.
        receiveBuffer = []
        isBusy = true
        pendingEqualizerSlot = slot
        connectionGeneration += 1
        let generation = connectionGeneration
        log("Conectando a \(device.name) (\(device.address)) para poner EQ en \(slot.displayName)…")
        // Scheduled before connect() — see the identical comment in
        // connectAndSetNoiseCancellingMode for why (a hung connect used to
        // leave isBusy stuck forever with no recovery).
        scheduleGiveUpWaitingForEqualizerConfirmation(generation: generation)

        var capturedTask: Task<Void, Never>?
        channel.connect(to: device) { [weak self] success in
            guard let self else { return }
            guard self.connectionGeneration == generation else { return }
            self.isConnected = success
            self.log(success ? "Canal RFCOMM abierto" : "No se pudo abrir el canal RFCOMM")
            guard success else {
                self.isBusy = false
                self.pendingEqualizerSlot = nil
                return
            }

            self.sendInitHandshake()
            let task = Task { [weak self] in
                guard let self else { return }
                try? await Task.sleep(nanoseconds: self.interCommandDelayNanoseconds)
                guard !Task.isCancelled else { return }
                write()
                try? await Task.sleep(nanoseconds: self.interCommandDelayNanoseconds)
                guard !Task.isCancelled else { return }
                self.requestEqualizerStatus()
                // Same rationale as the ANC flow: isBusy/pendingEqualizerSlot
                // clear on the device's actual confirmation, not here.
            }
            self.probeTask = task
            capturedTask = task
        }
        return capturedTask
    }

    /// Safety net for EQ writes/selects — see the identical rationale in
    /// `scheduleGiveUpWaitingForConfirmation` (ANC). Must be scheduled
    /// before `channel.connect()` for the same reason.
    private func scheduleGiveUpWaitingForEqualizerConfirmation(generation: Int) {
        Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: self.confirmationTimeoutNanoseconds)
            guard self.connectionGeneration == generation, self.pendingEqualizerSlot != nil else { return }
            self.log("Sin confirmación del ecualizador tras varios segundos — liberando el control")
            self.isBusy = false
            self.pendingEqualizerSlot = nil
            self.scheduleAutoDisconnect(generation: generation)
        }
    }

    /// Closes the RFCOMM channel a short while after a command finishes,
    /// unless a newer connect attempt has since started (checked via
    /// `generation`) — otherwise the channel stays open indefinitely just
    /// receiving/acking unrelated device notifications (see README
    /// "Protocolo Sony" — the `0xc9,0x01` field).
    private func scheduleAutoDisconnect(generation: Int) {
        Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: self.postCommandDisconnectDelayNanoseconds)
            guard self.connectionGeneration == generation else { return }
            self.disconnect()
        }
    }

    func disconnect() {
        probeTask?.cancel()
        probeTask = nil
        channel.disconnect()
        isConnected = false
        isBusy = false
        pendingNoiseCancellingMode = nil
        pendingEqualizerSlot = nil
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
    private func nextSequenceNumber() -> UInt8 {
        defer { sequenceNumber = sequenceNumber == 0 ? 1 : 0 }
        return sequenceNumber
    }

    private func handleIncoming(_ bytes: [UInt8]) {
        receiveBuffer.append(contentsOf: bytes)
        while let frame = extractFrame() {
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
                log("  (no se pudo decodificar como SonyPacket — checksum/tamaño no coincide)")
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
            isBusy = false
            pendingNoiseCancellingMode = nil
            scheduleAutoDisconnect(generation: connectionGeneration)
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
            isBusy = false
            pendingEqualizerSlot = nil
            scheduleAutoDisconnect(generation: connectionGeneration)
        }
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
