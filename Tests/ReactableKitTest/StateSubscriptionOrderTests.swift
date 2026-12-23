//
//  StateSubscriptionOrderTests.swift
//  ReactableKit
//

import Combine
import Testing
@testable import ReactableKit

private final class CounterReactable: Reactable, Sendable {
    enum Action { case increase }
    enum Mutation { case increase }
    struct State { var count = 0 }

    let initialState = State()

    func mutate(action: Action) -> AnyPublisher<Mutation, Never> {
        .just(.increase)
    }

    func reduce(state: inout State, mutation: Mutation) {
        state.count += 1
    }
}

@MainActor
struct StateSubscriptionOrderTests {
    @Test
    func deliversEachStateInSubscriptionOrder() async {
        let reactable = CounterReactable()
        let subscriberIndices = Array(0..<50)
        var cancellables = Set<AnyCancellable>()
        var deliveryOrder: [Int] = []
        for index in subscriberIndices {
            reactable.state
                .sink { _ in deliveryOrder.append(index) }
                .store(in: &cancellables)
        }

        await reactable.asyncAction(.increase)
        #expect(deliveryOrder == subscriberIndices)

        deliveryOrder = []
        await reactable.asyncAction(.increase)
        #expect(deliveryOrder == subscriberIndices)
    }

    @Test
    func keepsOrderAfterCancellingAndResubscribing() async {
        let reactable = CounterReactable()
        var deliveryOrder: [String] = []
        let first = reactable.state.sink { _ in deliveryOrder.append("first") }
        let second = reactable.state.sink { _ in deliveryOrder.append("second") }
        let third = reactable.state.sink { _ in deliveryOrder.append("third") }

        first.cancel()
        let resubscribed = reactable.state.sink { _ in deliveryOrder.append("resubscribed") }
        await reactable.asyncAction(.increase)

        #expect(deliveryOrder == ["second", "third", "resubscribed"])
        [second, third, resubscribed].forEach { $0.cancel() }
    }

    @Test
    func doesNotReplayStateToNewSubscribers() async {
        let reactable = CounterReactable()
        reactable.initialize()
        await reactable.asyncAction(.increase)
        var received: [Int] = []

        let cancellable = reactable.state.sink { received.append($0.count) }
        #expect(received.isEmpty)

        await reactable.asyncAction(.increase)
        #expect(received == [2])
        cancellable.cancel()
    }

    @Test
    func cancellingDuringDeliveryStopsLaterSubscriber() async {
        let reactable = CounterReactable()
        var deliveryOrder: [String] = []
        var second: AnyCancellable?
        let first = reactable.state.sink { _ in
            deliveryOrder.append("first")
            second?.cancel()
        }
        second = reactable.state.sink { _ in deliveryOrder.append("second") }

        await reactable.asyncAction(.increase)

        #expect(deliveryOrder == ["first"])
        first.cancel()
    }

    @Test
    func subscribingDuringDeliveryStartsWithNextState() async {
        let reactable = CounterReactable()
        var received: [Int] = []
        var inner: AnyCancellable?
        let outer = reactable.state.sink { _ in
            guard inner == nil else { return }
            inner = reactable.state.sink { received.append($0.count) }
        }

        await reactable.asyncAction(.increase)
        #expect(received.isEmpty)

        await reactable.asyncAction(.increase)
        #expect(received == [2])
        outer.cancel()
    }

    @Test
    func deliversOnlyRequestedDemand() async {
        let reactable = CounterReactable()
        var received: [Int] = []
        var subscription: (any Subscription)?
        reactable.state.subscribe(AnySubscriber(
            receiveSubscription: {
                subscription = $0
                $0.request(.max(1))
            },
            receiveValue: {
                received.append($0.count)
                return .none
            }
        ))

        await reactable.asyncAction(.increase)
        await reactable.asyncAction(.increase)
        #expect(received == [1])

        subscription?.request(.max(1))
        await reactable.asyncAction(.increase)
        #expect(received == [1, 3])
        subscription?.cancel()
    }

    @Test
    func cancellingReleasesSubscriber() {
        final class CapturedObject {}
        let reactable = CounterReactable()
        var capturedObject: CapturedObject? = CapturedObject()
        weak let weakCapturedObject = capturedObject
        let cancellable = reactable.state.sink { [capturedObject] _ in _ = capturedObject }
        capturedObject = nil
        #expect(weakCapturedObject != nil)

        cancellable.cancel()
        #expect(weakCapturedObject == nil)
    }
}
