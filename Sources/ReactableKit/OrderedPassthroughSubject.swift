//
//  OrderedPassthroughSubject.swift
//  ReactableKit
//

import Foundation
import Combine

final class OrderedPassthroughSubject<Output>: Publisher, @unchecked Sendable {
    typealias Failure = Never

    private var subscriptions: [SubjectSubscription] = []
    private let subscriptionsLock = NSLock()
    private let deliveryLock = NSRecursiveLock()

    func send(_ value: Output) {
        self.deliveryLock.perform {
            let subscriptions = self.subscriptionsLock.perform { self.subscriptions }
            subscriptions.forEach { $0.deliver(value) }
        }
    }

    func receive<S: Subscriber>(subscriber: S) where S.Input == Output, S.Failure == Never {
        let subscription = SubjectSubscription(subscriber: AnySubscriber(subscriber), subject: self)
        self.subscriptionsLock.perform { self.subscriptions.append(subscription) }
        subscriber.receive(subscription: subscription)
    }

    private func remove(_ subscription: SubjectSubscription) {
        self.subscriptionsLock.perform { self.subscriptions.removeAll { $0 === subscription } }
    }
}

private extension OrderedPassthroughSubject {
    final class SubjectSubscription: Subscription, @unchecked Sendable {
        private var subscriber: AnySubscriber<Output, Never>?
        private var demand: Subscribers.Demand = .none
        private weak var subject: OrderedPassthroughSubject?
        private let lock = NSLock()

        init(subscriber: AnySubscriber<Output, Never>, subject: OrderedPassthroughSubject) {
            self.subscriber = subscriber
            self.subject = subject
        }

        func deliver(_ value: Output) {
            let subscriber = self.lock.perform { () -> AnySubscriber<Output, Never>? in
                guard self.demand > .none, let subscriber = self.subscriber else { return nil }
                self.demand -= 1
                return subscriber
            }
            guard let subscriber else { return }
            let additionalDemand = subscriber.receive(value)
            self.lock.perform { self.demand += additionalDemand }
        }

        func request(_ demand: Subscribers.Demand) {
            self.lock.perform { self.demand += demand }
        }

        func cancel() {
            let releasedSubscriber = self.lock.perform {
                defer { self.subscriber = nil }
                return self.subscriber
            }
            withExtendedLifetime(releasedSubscriber) {
                self.subject?.remove(self)
            }
        }
    }
}
