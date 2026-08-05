import XCTest
@testable import SonyHeadphonesMac

@MainActor
final class SonyDeviceProtocolClientTests: XCTestCase {
    private let device = BluetoothDeviceInfo(name: "WH-1000XM5", address: "AA:BB:CC:DD:EE:FF")

    private func makeClient(
        channel: FakeSonyRFCOMMChannel,
        idleDisconnectDelayNanoseconds: UInt64 = 1_000_000_000,
        confirmationTimeoutNanoseconds: UInt64 = 1_000_000_000,
        reusedSessionConfirmationTimeoutNanoseconds: UInt64 = 1_000_000_000
    ) -> SonyDeviceProtocolClient {
        SonyDeviceProtocolClient(
            channel: channel,
            interCommandDelayNanoseconds: 1_000_000,
            idleDisconnectDelayNanoseconds: idleDisconnectDelayNanoseconds,
            confirmationTimeoutNanoseconds: confirmationTimeoutNanoseconds,
            reusedSessionConfirmationTimeoutNanoseconds: reusedSessionConfirmationTimeoutNanoseconds
        )
    }

    /// Builds the exact frame the real device sends back to confirm a
    /// noise-cancelling SET request.
    private func setResponseFrame(for mode: SonyNoiseCancellingMode) -> [UInt8] {
        let payload = [SonyCommand.noiseCancellingSetResponseOpcode, SonyCommand.noiseCancellingFieldID]
            + SonyCommand.noiseCancellingModeValue(for: mode)
        return SonyPacketCodec.encode(SonyPacket(dataType: SonyCommand.commandDataType, sequenceNumber: 0, payload: payload))
    }

    /// Builds the frame the real device sends back for an equalizer status
    /// GET (`0x56`/`0x57`) — this is what confirms an EQ write landed.
    private func equalizerStatusResponseFrame(slot: SonyEqualizerSlot, bands: SonyEqualizerBands) -> [UInt8] {
        let payload = [SonyCommand.equalizerGetResponseOpcode, SonyCommand.equalizerFieldID, slot.rawValue, SonyCommand.equalizerBandCountByte]
            + bands.values
        return SonyPacketCodec.encode(SonyPacket(dataType: SonyCommand.commandDataType, sequenceNumber: 0, payload: payload))
    }

    func testSuccessfulConnectSendsInitHandshakeFirst() async {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)

        await client.connectAndProbe(device: device)?.value

        XCTAssertTrue(client.isConnected)
        XCTAssertEqual(channel.connectedDevice, device)
        XCTAssertFalse(channel.sentFrames.isEmpty)

        let firstPacket = SonyPacketCodec.decode(channel.sentFrames[0])
        XCTAssertEqual(firstPacket?.dataType, SonyCommand.initDataType)
        XCTAssertEqual(firstPacket?.payload, [])
    }

    func testIgnoresNewRequestWhileBusy() async {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)

        let firstTask = client.connectAndProbe(device: device, commands: [.battery])
        XCTAssertTrue(client.isBusy)

        // A second request arriving before the first finishes (e.g. a
        // duplicate/rapid tap) must be dropped, not cancel-and-replace the
        // in-flight one — that was the bug that made the ANC picker need
        // several taps to actually take effect.
        let secondTask = client.connectAndSetNoiseCancellingMode(device: device, mode: .off)
        XCTAssertNil(secondTask)

        await firstTask?.value

        // Only the handshake + battery from the first request were sent.
        XCTAssertEqual(channel.sentFrames.count, 4)
        XCTAssertFalse(client.isBusy)
    }

    func testAcceptsNewRequestOnceThePreviousOneFinished() async {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)

        await client.connectAndProbe(device: device, commands: [.battery])?.value
        XCTAssertFalse(client.isBusy)

        let secondTask = client.connectAndSetNoiseCancellingMode(device: device, mode: .off)
        XCTAssertNotNil(secondTask)
        await secondTask?.value

        // Still busy — the SET was sent but not yet confirmed by the device.
        XCTAssertTrue(client.isBusy)

        channel.simulateReceived(setResponseFrame(for: .off))

        XCTAssertFalse(client.isBusy)
    }

    func testCanProbeASingleCommandInIsolation() async {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)

        await client.connectAndProbe(device: device, commands: [.noiseCancellingStatus])?.value

        // Just the handshake (3 frames) + the one requested command — no battery request mixed in.
        XCTAssertEqual(channel.sentFrames.count, 4)
        let commandPacket = SonyPacketCodec.decode(channel.sentFrames[3])
        XCTAssertEqual(commandPacket?.payload, SonyCommand.noiseCancellingStatusRequestPayload)
    }

    func testProbeSequenceSendsBatteryThenNoiseCancellingRequests() async {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)

        await client.connectAndProbe(device: device)?.value

        XCTAssertEqual(channel.sentFrames.count, 5)

        let battery = SonyPacketCodec.decode(channel.sentFrames[3])
        XCTAssertEqual(battery?.dataType, SonyCommand.commandDataType)
        XCTAssertEqual(battery?.payload, SonyCommand.batteryLevelRequestPayload)

        let ancStatus = SonyPacketCodec.decode(channel.sentFrames[4])
        XCTAssertEqual(ancStatus?.dataType, SonyCommand.commandDataType)
        XCTAssertEqual(ancStatus?.payload, SonyCommand.noiseCancellingStatusRequestPayload)
    }

    func testSequenceNumbersIncrementAcrossSentPackets() async {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)

        await client.connectAndProbe(device: device)?.value

        // The real protocol toggles a single sequence bit rather than
        // incrementing indefinitely — confirmed against real captures.
        let sequenceNumbers = channel.sentFrames.compactMap { SonyPacketCodec.decode($0)?.sequenceNumber }
        XCTAssertEqual(sequenceNumbers, [0, 1, 0, 1, 0])
    }

    func testFailedConnectDoesNotSendAnything() async {
        let channel = FakeSonyRFCOMMChannel()
        channel.connectResult = false
        let client = makeClient(channel: channel)

        await client.connectAndProbe(device: device)?.value

        XCTAssertFalse(client.isConnected)
        XCTAssertTrue(channel.sentFrames.isEmpty)
        XCTAssertTrue(client.connectionLog.contains { $0.contains("No se pudo abrir") })
    }

    /// Regression test: a prior session leaving a dangling, unterminated
    /// frame in the receive buffer (channel dropped mid-frame, or a stale
    /// notification arrived right as the app reconnected for the next
    /// action) must not corrupt the next session's decode. Reconnecting
    /// happens on every single ANC/EQ change (each is its own connect), so
    /// this can happen many times per app run — this bit us once already
    /// as an "equalizer randomly shows the wrong preset after changing ANC
    /// mode" report.
    func testReceiveBufferDoesNotLeakStaleBytesAcrossReconnects() async {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)

        // Leftover, never-terminated frame from an earlier session.
        channel.simulateReceived([SonyPacketCodec.startByte, 0xff, 0xff, 0xff])

        let bands = SonyEqualizerBands(values: [0x0a, 0x14, 0x0a, 0x0a, 0x0a, 0x0a])
        await client.connectAndProbe(device: device, commands: [.equalizerStatus])?.value
        channel.simulateReceived(equalizerStatusResponseFrame(slot: .custom1, bands: bands))

        XCTAssertEqual(client.equalizer, SonyEqualizerState(slot: .custom1, bands: bands))
    }

    func testDecodesAndLogsAValidIncomingFrame() {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)
        let frame = SonyPacketCodec.encode(SonyPacket(dataType: 0x0c, sequenceNumber: 7, payload: [0x55]))

        channel.simulateReceived(frame)

        XCTAssertTrue(client.connectionLog.contains { $0.contains("dataType=0x0c") && $0.contains("seq=7") })
    }

    /// Regression test: acks must carry the *toggled* sequence bit, not an
    /// echo of the packet being acked — confirmed across 163 request/ack
    /// pairs in a real capture (2026-07-30). Echoing instead of toggling
    /// (an earlier version of this code did that) means the device never
    /// recognizes the ack and keeps retransmitting, which is what caused
    /// the multi-second stalls before ANC/EQ responses ever arrived.
    func testAcksNonAckIncomingPacketsWithToggledSequenceNumber() {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)

        channel.simulateReceived(SonyPacketCodec.encode(SonyPacket(dataType: 0x0c, sequenceNumber: 0, payload: [0x25, 0x00])))
        channel.simulateReceived(SonyPacketCodec.encode(SonyPacket(dataType: 0x0c, sequenceNumber: 1, payload: [0x25, 0x00])))

        let acks = channel.sentFrames.compactMap(SonyPacketCodec.decode).filter { $0.dataType == SonyCommand.ackDataType }
        XCTAssertEqual(acks.map(\.sequenceNumber), [1, 0])
        XCTAssertTrue(acks.allSatisfy { $0.payload == [] })
    }

    func testDoesNotAckAnIncomingAckPacket() {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)
        let ackFrame = SonyPacketCodec.encode(SonyPacket(dataType: SonyCommand.ackDataType, sequenceNumber: 0, payload: []))

        channel.simulateReceived(ackFrame)

        XCTAssertTrue(channel.sentFrames.isEmpty)
    }

    func testReassemblesFrameDeliveredInFragments() {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)
        let frame = SonyPacketCodec.encode(SonyPacket(dataType: 0x0c, sequenceNumber: 2, payload: [0x01, 0x02, 0x03]))
        let midpoint = frame.count / 2

        channel.simulateReceived(Array(frame[..<midpoint]))
        XCTAssertFalse(client.connectionLog.contains { $0.contains("seq=2") })

        channel.simulateReceived(Array(frame[midpoint...]))
        XCTAssertTrue(client.connectionLog.contains { $0.contains("seq=2") })
    }

    func testMalformedFrameLogsWithoutCrashing() {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)

        channel.simulateReceived([SonyPacketCodec.startByte, 0xff, 0xff, SonyPacketCodec.endByte])

        XCTAssertTrue(client.connectionLog.contains { $0.contains("no se pudo decodificar") })
    }

    func testChannelClosedMarksDisconnected() async {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)
        await client.connectAndProbe(device: device)?.value
        XCTAssertTrue(client.isConnected)

        channel.simulateClosed()

        XCTAssertFalse(client.isConnected)
    }

    /// Regression test: every `connect()` closes whatever channel was
    /// already open *before* opening a new one — including its own, since
    /// a fresh SET always tears down a lingering probe/previous-session
    /// channel first. That routine closure must not be mistaken for "the
    /// pending operation is done" and clear busy/pending state, or the UI
    /// (and a new tap) would think a change had landed before it actually
    /// sent, while the original request's still-in-flight write lands
    /// late over whatever session is open by then. This is what made
    /// "needs 2-3 clicks" survive even after the ack/handshake fixes.
    func testChannelClosedDuringPendingSetDoesNotClearBusyOrPendingMode() async {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)

        let task = client.connectAndSetNoiseCancellingMode(device: device, mode: .off)

        channel.simulateClosed()

        XCTAssertTrue(client.isBusy)
        XCTAssertEqual(client.pendingNoiseCancellingMode, .off)

        channel.simulateReceived(setResponseFrame(for: .off))
        await task?.value

        XCTAssertFalse(client.isBusy)
        XCTAssertNil(client.pendingNoiseCancellingMode)
    }

    func testDisconnectStopsAndResetsState() async {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)
        await client.connectAndProbe(device: device)?.value

        client.disconnect()

        XCTAssertEqual(channel.disconnectCallCount, 1)
        XCTAssertFalse(client.isConnected)
    }

    func testConnectAndSetNoiseCancellingModeSendsInitThenSetPayload() async {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)

        await client.connectAndSetNoiseCancellingMode(device: device, mode: .ambientSound)?.value

        XCTAssertEqual(channel.sentFrames.count, 4)
        let initPacket = SonyPacketCodec.decode(channel.sentFrames[0])
        XCTAssertEqual(initPacket?.dataType, SonyCommand.initDataType)

        let setPacket = SonyPacketCodec.decode(channel.sentFrames[3])
        XCTAssertEqual(setPacket?.payload, SonyCommand.setNoiseCancellingModePayload(.ambientSound))
    }

    func testGetResponseUpdatesPublishedNoiseCancellingMode() {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)
        let payload = [SonyCommand.noiseCancellingGetResponseOpcode, SonyCommand.noiseCancellingFieldID]
            + SonyCommand.noiseCancellingModeValue(for: .noiseCancelling)
        let frame = SonyPacketCodec.encode(SonyPacket(dataType: SonyCommand.commandDataType, sequenceNumber: 0, payload: payload))

        channel.simulateReceived(frame)

        XCTAssertEqual(client.noiseCancellingMode, .noiseCancelling)
    }

    func testSetResponseUpdatesPublishedNoiseCancellingMode() {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)
        let payload = [SonyCommand.noiseCancellingSetResponseOpcode, SonyCommand.noiseCancellingFieldID]
            + SonyCommand.noiseCancellingModeValue(for: .off)
        let frame = SonyPacketCodec.encode(SonyPacket(dataType: SonyCommand.commandDataType, sequenceNumber: 0, payload: payload))

        channel.simulateReceived(frame)

        XCTAssertEqual(client.noiseCancellingMode, .off)
    }

    func testUnrelatedPacketDoesNotUpdateNoiseCancellingMode() {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)
        let frame = SonyPacketCodec.encode(SonyPacket(dataType: SonyCommand.commandDataType, sequenceNumber: 0, payload: [0xaa, 0xbb]))

        channel.simulateReceived(frame)

        XCTAssertNil(client.noiseCancellingMode)
    }

    func testPendingNoiseCancellingModeIsSetWhileInFlightAndClearedOnlyAfterConfirmation() async {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)

        let task = client.connectAndSetNoiseCancellingMode(device: device, mode: .noiseCancelling)
        XCTAssertEqual(client.pendingNoiseCancellingMode, .noiseCancelling)

        await task?.value

        // Sending the SET isn't enough — clearing "pending" before the
        // device actually confirms was the bug that let a second tap race
        // the first (see README "Protocolo Sony" for the writeup).
        XCTAssertEqual(client.pendingNoiseCancellingMode, .noiseCancelling)
        XCTAssertTrue(client.isBusy)

        channel.simulateReceived(setResponseFrame(for: .noiseCancelling))

        XCTAssertNil(client.pendingNoiseCancellingMode)
        XCTAssertFalse(client.isBusy)
    }

    func testGivesUpWaitingForConfirmationAfterTimeout() async throws {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel, confirmationTimeoutNanoseconds: 10_000_000)

        await client.connectAndSetNoiseCancellingMode(device: device, mode: .noiseCancelling)?.value
        XCTAssertTrue(client.isBusy)

        // No confirmation ever arrives — the safety-net timeout must
        // eventually release the UI instead of leaving it stuck forever.
        try await Task.sleep(nanoseconds: 60_000_000)

        XCTAssertFalse(client.isBusy)
        XCTAssertNil(client.pendingNoiseCancellingMode)
    }

    /// Regression test: the safety-net timeout used to be scheduled only
    /// *inside* the RFCOMM connect's completion closure, so if the
    /// underlying connect (SDP query / channel open) itself hung and never
    /// called back — observed against real hardware — the timeout never
    /// got scheduled either, leaving isBusy stuck forever with no
    /// recovery short of quitting the app. Reported as "the ANC/EQ picker
    /// gets stuck loading and never comes back".
    func testGivesUpWaitingForConfirmationEvenIfConnectItselfHangs() async throws {
        let channel = FakeSonyRFCOMMChannel()
        channel.hangsOnConnect = true
        let client = makeClient(channel: channel, confirmationTimeoutNanoseconds: 10_000_000)

        let task = client.connectAndSetNoiseCancellingMode(device: device, mode: .noiseCancelling)
        XCTAssertNil(task, "connect() never calls back, so no task can be captured")
        XCTAssertTrue(client.isBusy)

        try await Task.sleep(nanoseconds: 60_000_000)

        XCTAssertFalse(client.isBusy)
        XCTAssertNil(client.pendingNoiseCancellingMode)
    }

    func testIgnoredRequestDoesNotChangePendingNoiseCancellingMode() {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)

        _ = client.connectAndSetNoiseCancellingMode(device: device, mode: .ambientSound)
        XCTAssertEqual(client.pendingNoiseCancellingMode, .ambientSound)

        // Second tap while the first is still in flight must be dropped —
        // pendingNoiseCancellingMode must keep reflecting the request that
        // actually went out, not this ignored one.
        _ = client.connectAndSetNoiseCancellingMode(device: device, mode: .off)
        XCTAssertEqual(client.pendingNoiseCancellingMode, .ambientSound)
    }

    func testChannelDisconnectsOnceTheSessionHasBeenIdleAfterAConfirmedCommand() async throws {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel, idleDisconnectDelayNanoseconds: 5_000_000)

        await client.connectAndSetNoiseCancellingMode(device: device, mode: .off)?.value
        channel.simulateReceived(setResponseFrame(for: .off))
        XCTAssertEqual(channel.disconnectCallCount, 0)

        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertEqual(channel.disconnectCallCount, 1)
    }

    func testIdleDisconnectDoesNotFireIfANewerRequestStartedMeanwhile() async throws {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel, idleDisconnectDelayNanoseconds: 20_000_000)

        await client.connectAndSetNoiseCancellingMode(device: device, mode: .off)?.value
        channel.simulateReceived(setResponseFrame(for: .off))

        // Start a newer request before the first's auto-disconnect fires.
        let secondTask = client.connectAndSetNoiseCancellingMode(device: device, mode: .noiseCancelling)
        await secondTask?.value
        channel.simulateReceived(setResponseFrame(for: .noiseCancelling))

        try await Task.sleep(nanoseconds: 30_000_000)

        // Only the second request's own eventual auto-disconnect should
        // count — the first (older-generation) one must have backed off.
        XCTAssertEqual(channel.disconnectCallCount, 1)
    }

    // MARK: - Session reuse

    /// The channel used to be dropped a couple of seconds after every
    /// command, so each ANC/EQ change paid a fresh SDP query, RFCOMM open
    /// and handshake — that reconnect, not the protocol itself, was where
    /// most of the "it takes a second or two to switch modes" came from.
    func testSecondActionReusesTheOpenSessionInsteadOfReconnecting() async {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)

        await client.connectAndSetNoiseCancellingMode(device: device, mode: .off)?.value
        channel.simulateReceived(setResponseFrame(for: .off))
        XCTAssertEqual(channel.connectCallCount, 1)
        let framesAfterFirst = channel.sentFrames.count

        await client.connectAndSetNoiseCancellingMode(device: device, mode: .noiseCancelling)?.value

        XCTAssertEqual(channel.connectCallCount, 1, "must not reconnect for a follow-up action")
        // Just the SET — no init/connect/device-info preamble repeated.
        XCTAssertEqual(channel.sentFrames.count, framesAfterFirst + 1)
        XCTAssertEqual(
            SonyPacketCodec.decode(channel.sentFrames[framesAfterFirst])?.payload,
            SonyCommand.setNoiseCancellingModePayload(.noiseCancelling)
        )
    }

    func testSessionIsNotReusedAfterTheChannelClosed() async {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)

        await client.connectAndSetNoiseCancellingMode(device: device, mode: .off)?.value
        channel.simulateReceived(setResponseFrame(for: .off))
        channel.simulateClosed()

        await client.connectAndSetNoiseCancellingMode(device: device, mode: .noiseCancelling)?.value

        XCTAssertEqual(channel.connectCallCount, 2, "a closed channel can't be reused")
        XCTAssertEqual(
            SonyPacketCodec.decode(channel.sentFrames.last!)?.payload,
            SonyCommand.setNoiseCancellingModePayload(.noiseCancelling)
        )
    }

    func testSessionIsNotReusedForADifferentDevice() async {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)
        let otherDevice = BluetoothDeviceInfo(name: "Other", address: "11:22:33:44:55:66")

        await client.connectAndSetNoiseCancellingMode(device: device, mode: .off)?.value
        channel.simulateReceived(setResponseFrame(for: .off))

        await client.connectAndSetNoiseCancellingMode(device: otherDevice, mode: .off)?.value

        XCTAssertEqual(channel.connectCallCount, 2)
        XCTAssertEqual(channel.connectedDevice, otherDevice)
    }

    /// An RFCOMM channel can die without `rfcommChannelClosed` ever firing,
    /// so a reused session can look live while silently swallowing writes.
    /// That must recover by itself rather than making the user tap again
    /// and wonder why nothing happened.
    func testUnansweredReusedSessionReconnectsAndRetriesOnItsOwn() async throws {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel, reusedSessionConfirmationTimeoutNanoseconds: 10_000_000)

        await client.connectAndSetNoiseCancellingMode(device: device, mode: .off)?.value
        channel.simulateReceived(setResponseFrame(for: .off))
        XCTAssertEqual(channel.connectCallCount, 1)

        // Reuses the (now silently dead) session and gets nothing back.
        await client.connectAndSetNoiseCancellingMode(device: device, mode: .noiseCancelling)?.value
        try await Task.sleep(nanoseconds: 60_000_000)

        XCTAssertEqual(channel.connectCallCount, 2, "must reconnect and re-send by itself")
        XCTAssertEqual(
            SonyPacketCodec.decode(channel.sentFrames.last!)?.payload,
            SonyCommand.setNoiseCancellingModePayload(.noiseCancelling)
        )
        XCTAssertTrue(client.isBusy, "the retry is a real in-flight request awaiting its own confirmation")

        channel.simulateReceived(setResponseFrame(for: .noiseCancelling))
        XCTAssertFalse(client.isBusy)
        XCTAssertNil(client.pendingNoiseCancellingMode)
    }

    /// The automatic retry must not itself retry — a permanently dead
    /// channel would otherwise reconnect in a loop forever.
    func testAutomaticRetryGivesUpInsteadOfLoopingWhenItAlsoGoesUnanswered() async throws {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(
            channel: channel,
            confirmationTimeoutNanoseconds: 10_000_000,
            reusedSessionConfirmationTimeoutNanoseconds: 10_000_000
        )

        await client.connectAndSetNoiseCancellingMode(device: device, mode: .off)?.value
        channel.simulateReceived(setResponseFrame(for: .off))
        await client.connectAndSetNoiseCancellingMode(device: device, mode: .noiseCancelling)?.value

        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertEqual(channel.connectCallCount, 2, "exactly one automatic retry")
        XCTAssertFalse(client.isBusy)
        XCTAssertNil(client.pendingNoiseCancellingMode)
    }

    /// The pre-command delay is a ceiling for a silent device, not a wait
    /// every action pays: once the device has actually answered the
    /// handshake there's nothing left to wait for.
    func testProceedsAsSoonAsTheDeviceAnswersInsteadOfWaitingTheFullDelay() async {
        let channel = FakeSonyRFCOMMChannel()
        let client = SonyDeviceProtocolClient(
            channel: channel,
            interCommandDelayNanoseconds: 2_000_000_000,
            idleDisconnectDelayNanoseconds: 10_000_000_000,
            confirmationTimeoutNanoseconds: 10_000_000_000
        )
        channel.framesToDeliverAfterSend = [
            SonyPacketCodec.encode(SonyPacket(dataType: SonyCommand.commandDataType, sequenceNumber: 0, payload: [0x25, 0x00]))
        ]

        let start = Date()
        await client.connectAndSetNoiseCancellingMode(device: device, mode: .off)?.value
        let elapsed = Date().timeIntervalSince(start)

        XCTAssertLessThan(elapsed, 0.5, "waited out the ceiling instead of the device's actual reply")
        XCTAssertTrue(channel.sentFrames.contains { SonyPacketCodec.decode($0)?.payload == SonyCommand.setNoiseCancellingModePayload(.off) })
    }

    // MARK: - Equalizer

    func testConnectAndSetEqualizerSendsInitThenWriteThenStatusRequest() async {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)
        let bands = SonyEqualizerBands(values: [0x0a, 0x14, 0x0a, 0x0a, 0x0a, 0x0a])

        await client.connectAndSetEqualizer(device: device, slot: .custom1, bands: bands)?.value

        XCTAssertEqual(channel.sentFrames.count, 5)
        XCTAssertEqual(SonyPacketCodec.decode(channel.sentFrames[0])?.dataType, SonyCommand.initDataType)
        XCTAssertEqual(SonyPacketCodec.decode(channel.sentFrames[3])?.payload, SonyCommand.setEqualizerPayload(slot: .custom1, bands: bands))
        XCTAssertEqual(SonyPacketCodec.decode(channel.sentFrames[4])?.payload, SonyCommand.equalizerStatusRequestPayload)
    }

    /// Regression test: preset selection must use the 4-byte
    /// select-without-writing-bands shape, not `setEqualizerPayload` — see
    /// `SonyCommand`'s doc comment for the "always shows Manual" bug this
    /// caused when the two were conflated.
    func testConnectAndSelectEqualizerSlotSendsSelectPayloadNotBandWrite() async {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)

        await client.connectAndSelectEqualizerSlot(device: device, slot: .bright)?.value

        XCTAssertEqual(channel.sentFrames.count, 5)
        XCTAssertEqual(SonyPacketCodec.decode(channel.sentFrames[3])?.payload, SonyCommand.selectEqualizerSlotPayload(slot: .bright))
        XCTAssertEqual(SonyPacketCodec.decode(channel.sentFrames[4])?.payload, SonyCommand.equalizerStatusRequestPayload)
    }

    func testPendingEqualizerSlotClearsOnlyAfterStatusConfirmationForSlotSelection() async {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)

        await client.connectAndSelectEqualizerSlot(device: device, slot: .bright)?.value

        XCTAssertEqual(client.pendingEqualizerSlot, .bright)
        XCTAssertTrue(client.isBusy)

        let bands = SonyEqualizerBands(values: SonyEqualizerSlot.bright.factoryBands!.values)
        channel.simulateReceived(equalizerStatusResponseFrame(slot: .bright, bands: bands))

        XCTAssertNil(client.pendingEqualizerSlot)
        XCTAssertFalse(client.isBusy)
        XCTAssertEqual(client.equalizer, SonyEqualizerState(slot: .bright, bands: bands))
    }

    func testPendingEqualizerSlotClearsOnlyAfterStatusConfirmation() async {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)
        let bands = SonyEqualizerBands(values: [0x0a, 0x14, 0x0a, 0x0a, 0x0a, 0x0a])

        await client.connectAndSetEqualizer(device: device, slot: .custom1, bands: bands)?.value

        XCTAssertEqual(client.pendingEqualizerSlot, .custom1)
        XCTAssertTrue(client.isBusy)

        channel.simulateReceived(equalizerStatusResponseFrame(slot: .custom1, bands: bands))

        XCTAssertNil(client.pendingEqualizerSlot)
        XCTAssertFalse(client.isBusy)
        XCTAssertEqual(client.equalizer, SonyEqualizerState(slot: .custom1, bands: bands))
    }

    func testEqualizerSetRequestWhileBusyIsIgnored() async {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)

        _ = client.connectAndSetEqualizer(device: device, slot: .custom1, bands: .flat)
        let secondTask = client.connectAndSetEqualizer(device: device, slot: .custom2, bands: .flat)

        XCTAssertNil(secondTask)
        XCTAssertEqual(client.pendingEqualizerSlot, .custom1)
    }

    func testEqualizerGivesUpWaitingForConfirmationAfterTimeout() async throws {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel, confirmationTimeoutNanoseconds: 10_000_000)

        await client.connectAndSetEqualizer(device: device, slot: .custom1, bands: .flat)?.value
        XCTAssertTrue(client.isBusy)

        try await Task.sleep(nanoseconds: 60_000_000)

        XCTAssertFalse(client.isBusy)
        XCTAssertNil(client.pendingEqualizerSlot)
    }

    /// Same regression as `testGivesUpWaitingForConfirmationEvenIfConnectItselfHangs`, for EQ.
    func testEqualizerGivesUpWaitingForConfirmationEvenIfConnectItselfHangs() async throws {
        let channel = FakeSonyRFCOMMChannel()
        channel.hangsOnConnect = true
        let client = makeClient(channel: channel, confirmationTimeoutNanoseconds: 10_000_000)

        let task = client.connectAndSetEqualizer(device: device, slot: .custom1, bands: .flat)
        XCTAssertNil(task)
        XCTAssertTrue(client.isBusy)

        try await Task.sleep(nanoseconds: 60_000_000)

        XCTAssertFalse(client.isBusy)
        XCTAssertNil(client.pendingEqualizerSlot)
    }

    func testEqualizerProbeCommandSendsStatusRequest() async {
        let channel = FakeSonyRFCOMMChannel()
        let client = makeClient(channel: channel)

        await client.connectAndProbe(device: device, commands: [.equalizerStatus])?.value

        XCTAssertEqual(channel.sentFrames.count, 4)
        XCTAssertEqual(SonyPacketCodec.decode(channel.sentFrames[3])?.payload, SonyCommand.equalizerStatusRequestPayload)
    }
}
