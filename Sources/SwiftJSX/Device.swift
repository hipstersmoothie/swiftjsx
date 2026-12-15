import Foundation
import SwiftUI
#if canImport(UIKit)
import AVFoundation
import Contacts
import ContactsUI
import EventKit
import EventKitUI
import HealthKit
import Photos
import PhotosUI
import UIKit
#endif

// The phone's own things, for JS: photos, the camera, contacts, the calendar
// and Health. The system pickers come first (choosing photos, a contact, adding
// an event in the system's sheet): they need no permission, because the person
// picks exactly what the app gets. Reading everything (all contacts, every
// event, Health data) or writing to the photo library needs a permission the
// manifest asks for and the person grants when installing.
//
// Pictures come back as `data:` URLs (JPEG, downscaled), which `<Image src>`
// shows and guests may load (they can't load `file:` URLs).

/// What each device command needs (nil: free, the person picks in a system sheet).
enum DeviceCommands {
    static let all: [String: GuestCapability?] = [
        "pickPhotos": nil,
        "savePhoto": .photos,
        "takePhoto": .camera,
        "pickContact": nil,
        "getContacts": .contacts,
        "addEvent": nil,
        "getEvents": .calendar,
        "healthTotal": .health,
        "healthDaily": .health,
        "healthSamples": .health,
        "healthSave": .health,
    ]

    static func feature(_ name: String) -> String {
        switch name {
        case "savePhoto": "Saving to the photo library"
        case "takePhoto": "The camera"
        case "getContacts": "Reading contacts"
        case "getEvents": "Reading the calendar"
        default: "Health data"
        }
    }

    /// Health types by name: what JS calls them, and which can be written.
    static let healthTypes = ["steps", "activeEnergy", "distance", "flights", "water", "heartRate", "restingHeartRate",
                              "bodyMass", "sleep", "workouts", "mindful"]
    static let healthWritable = ["water", "bodyMass", "mindful"]
}

/// A date from JS: an ISO 8601 string or milliseconds since 1970.
func jsDate(_ value: Any?) -> Date? {
    if let ms = value as? NSNumber, CFGetTypeID(ms) != CFBooleanGetTypeID() { return Date(timeIntervalSince1970: ms.doubleValue / 1000) }
    guard let string = value as? String else { return nil }
    let full = ISO8601DateFormatter()
    full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return full.date(from: string) ?? ISO8601DateFormatter().date(from: string)
        ?? { let day = ISO8601DateFormatter(); day.formatOptions = [.withFullDate]; return day.date(from: string) }()
}

/// A date for JS (ISO 8601, with milliseconds, like `Date.prototype.toISOString`).
func isoString(_ date: Date) -> String {
    let format = ISO8601DateFormatter()
    format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return format.string(from: date)
}

/// Device commands for one runtime. `done` gets a JSON value, or an error
/// message (rejected in JS).
@MainActor
final class DeviceServices {
    typealias Done = (Result<Any, DeviceError>) -> Void

    struct DeviceError: Error { let message: String }

    /// Delegates of sheets that are showing (the sheets hold them weakly).
    private var delegates: [NSObject] = []

    func handle(_ name: String, _ args: [String: Any], done: @escaping Done) {
        #if canImport(UIKit)
        switch name {
        case "pickPhotos": pickPhotos(args, done)
        case "savePhoto": savePhoto(args, done)
        case "takePhoto": takePhoto(args, done)
        case "pickContact": pickContact(done)
        case "getContacts": getContacts(args, done)
        case "addEvent": addEvent(args, done)
        case "getEvents": getEvents(args, done)
        case "healthTotal", "healthDaily", "healthSamples", "healthSave": health(name, args, done)
        default: done(.failure(DeviceError(message: "Unknown device command \(name)")))
        }
        #else
        done(.failure(DeviceError(message: "\(name) isn't available on this device.")))
        #endif
    }

    func close() {
        delegates = []
    }

    #if canImport(UIKit)
    private func keep(_ delegate: NSObject) { delegates.append(delegate) }
    private func release(_ delegate: NSObject) { delegates.removeAll { $0 === delegate } }

    // MARK: Photos

    /// `{ limit = 1, maxSize = 1600 }` → `[{ uri, width, height }]` (empty: cancelled).
    private func pickPhotos(_ args: [String: Any], _ done: @escaping Done) {
        guard let presenter = topViewController() else { return done(.success([Any]())) }
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = max(0, (args["limit"] as? NSNumber)?.intValue ?? 1)
        let maxSize = CGFloat((args["maxSize"] as? NSNumber)?.doubleValue ?? 1600)
        let picker = PHPickerViewController(configuration: configuration)
        let delegate = PhotoPickerDelegate { [weak self] results, delegate in
            self?.release(delegate)
            picker.dismiss(animated: true)
            let loaded = ImageBox(count: results.count)
            let group = DispatchGroup()
            for (index, result) in results.enumerated() where result.itemProvider.canLoadObject(ofClass: UIImage.self) {
                group.enter()
                result.itemProvider.loadObject(ofClass: UIImage.self) { image, _ in
                    loaded.set(index, image as? UIImage)
                    group.leave()
                }
            }
            group.notify(queue: .main) {
                MainActor.assumeIsolated { done(.success(loaded.images.compactMap { $0 }.map { Self.photo($0, maxSize: maxSize) })) }
            }
        }
        keep(delegate)
        picker.delegate = delegate
        presenter.present(picker, animated: true)
    }

    /// `{ uri }` (a `data:` URL, or http(s) the network policy allows: the
    /// runtime checks before this runs) → true when saved.
    private func savePhoto(_ args: [String: Any], _ done: @escaping Done) {
        guard let uri = args["uri"] as? String, let url = URL(string: uri) else {
            return done(.failure(DeviceError(message: "savePhoto needs { uri }: a data: URL or an image URL")))
        }
        Task {
            guard let data = try? await URLSession.shared.data(from: url).0, UIImage(data: data) != nil else {
                return done(.failure(DeviceError(message: "Couldn't load an image from \(uri.prefix(60))")))
            }
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                return done(.failure(DeviceError(message: "The person didn't allow saving to their photo library (Settings › Privacy › Photos).")))
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
                }
                done(.success(true))
            } catch {
                done(.failure(DeviceError(message: "Couldn't save the photo: \(error.localizedDescription)")))
            }
        }
    }

    /// `{ maxSize = 1600, facing = "back" }` → `{ uri, width, height }` or null (cancelled).
    private func takePhoto(_ args: [String: Any], _ done: @escaping Done) {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            return done(.failure(DeviceError(message: "This device has no camera (the simulator doesn't).")))
        }
        guard let presenter = topViewController() else { return done(.success(NSNull())) }
        let maxSize = CGFloat((args["maxSize"] as? NSNumber)?.doubleValue ?? 1600)
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraDevice = args["facing"] as? String == "front" ? .front : .rear
        let delegate = CameraPickerDelegate { [weak self] image, delegate in
            self?.release(delegate)
            picker.dismiss(animated: true)
            done(.success(image.map { Self.photo($0, maxSize: maxSize) } ?? NSNull()))
        }
        keep(delegate)
        picker.delegate = delegate
        presenter.present(picker, animated: true)
    }

    static func photo(_ image: UIImage, maxSize: CGFloat) -> [String: Any] {
        let scale = min(1, maxSize / max(image.size.width, image.size.height, 1))
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        let data = resized.jpegData(compressionQuality: 0.8) ?? Data()
        return ["uri": "data:image/jpeg;base64," + data.base64EncodedString(), "width": size.width, "height": size.height]
    }

    // MARK: Contacts

    /// → a contact, or null when cancelled. No permission: the person picks one.
    private func pickContact(_ done: @escaping Done) {
        guard let presenter = topViewController() else { return done(.success(NSNull())) }
        let picker = CNContactPickerViewController()
        let delegate = ContactPickerDelegate { [weak self] contact, delegate in
            self?.release(delegate)
            done(.success(contact.map(Self.contact) ?? NSNull()))
        }
        keep(delegate)
        picker.delegate = delegate
        presenter.present(picker, animated: true)
    }

    /// `{ name?, limit = 200 }` → contacts (needs "contacts").
    private func getContacts(_ args: [String: Any], _ done: @escaping Done) {
        let store = CNContactStore()
        let limit = (args["limit"] as? NSNumber)?.intValue ?? 200
        let name = args["name"] as? String
        let finish = UncheckedSendable(done)
        let shared = UncheckedSendable(store)
        Task.detached {
            let store = shared.value
            do {
                guard try await store.requestAccess(for: .contacts) else {
                    return await MainActor.run { finish.value(.failure(DeviceError(message: "The person didn't allow reading contacts (Settings › Privacy › Contacts)."))) }
                }
                let request = CNContactFetchRequest(keysToFetch: Self.contactKeys)
                if let name, !name.isEmpty { request.predicate = CNContact.predicateForContacts(matchingName: name) }
                request.sortOrder = .givenName
                var found: [CNContact] = []
                try store.enumerateContacts(with: request) { contact, stop in
                    found.append(contact)
                    if found.count >= limit { stop.pointee = true }
                }
                let list = UncheckedSendable(found)
                await MainActor.run { finish.value(.success(list.value.map(Self.contact))) }
            } catch {
                let message = error.localizedDescription
                await MainActor.run { finish.value(.failure(DeviceError(message: "Couldn't read contacts: \(message)"))) }
            }
        }
    }

    nonisolated static var contactKeys: [CNKeyDescriptor] { [
        CNContactIdentifierKey, CNContactGivenNameKey, CNContactFamilyNameKey, CNContactOrganizationNameKey,
        CNContactPhoneNumbersKey, CNContactEmailAddressesKey, CNContactBirthdayKey,
    ].map { $0 as CNKeyDescriptor } }

    nonisolated static func contact(_ contact: CNContact) -> [String: Any] {
        func label(_ raw: String?) -> String { raw.map { CNLabeledValue<NSString>.localizedString(forLabel: $0) } ?? "" }
        var out: [String: Any] = [
            "id": contact.identifier,
            "name": CNContactFormatter.string(from: contact, style: .fullName) ?? contact.organizationName,
            "givenName": contact.givenName, "familyName": contact.familyName,
            "phones": contact.isKeyAvailable(CNContactPhoneNumbersKey)
                ? contact.phoneNumbers.map { ["label": label($0.label), "number": $0.value.stringValue] } : [],
            "emails": contact.isKeyAvailable(CNContactEmailAddressesKey)
                ? contact.emailAddresses.map { ["label": label($0.label), "address": $0.value as String] } : [],
        ]
        if contact.isKeyAvailable(CNContactOrganizationNameKey), !contact.organizationName.isEmpty { out["organization"] = contact.organizationName }
        if contact.isKeyAvailable(CNContactBirthdayKey), let birthday = contact.birthday {
            out["birthday"] = ["month": birthday.month, "day": birthday.day, "year": birthday.year == NSDateComponentUndefined ? NSNull() : birthday.year as Any]
        }
        return out
    }

    // MARK: Calendar

    /// `{ title, start, end?, allDay?, location?, notes?, url? }`: the system's
    /// own event sheet, filled in; the person saves or cancels. → "saved" or "cancelled".
    private func addEvent(_ args: [String: Any], _ done: @escaping Done) {
        guard let presenter = topViewController() else { return done(.success("cancelled")) }
        let store = EKEventStore()
        let event = EKEvent(eventStore: store)
        event.title = args["title"] as? String ?? ""
        let start = jsDate(args["start"]) ?? Date()
        event.startDate = start
        event.endDate = jsDate(args["end"]) ?? start.addingTimeInterval(3600)
        event.isAllDay = args["allDay"] as? Bool ?? false
        event.location = args["location"] as? String
        event.notes = args["notes"] as? String
        event.url = (args["url"] as? String).flatMap(URL.init(string:))
        let sheet = EKEventEditViewController()
        sheet.eventStore = store
        sheet.event = event
        let delegate = EventEditDelegate { [weak self] action, delegate in
            self?.release(delegate)
            sheet.dismiss(animated: true)
            done(.success(action == .saved ? "saved" : "cancelled"))
        }
        keep(delegate)
        sheet.editViewDelegate = delegate
        presenter.present(sheet, animated: true)
    }

    /// `{ start, end, limit = 500 }` → events in that range (needs "calendar").
    private func getEvents(_ args: [String: Any], _ done: @escaping Done) {
        let start = jsDate(args["start"]) ?? Calendar.current.startOfDay(for: Date())
        let end = jsDate(args["end"]) ?? start.addingTimeInterval(7 * 86400)
        let limit = (args["limit"] as? NSNumber)?.intValue ?? 500
        let store = EKEventStore()
        Task {
            do {
                guard try await store.requestFullAccessToEvents() else {
                    return done(.failure(DeviceError(message: "The person didn't allow reading their calendar (Settings › Privacy › Calendars).")))
                }
                let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil)).prefix(limit)
                done(.success(events.map { event -> [String: Any] in
                    var out: [String: Any] = [
                        "id": event.eventIdentifier ?? "", "title": event.title ?? "",
                        "start": isoString(event.startDate), "end": isoString(event.endDate), "allDay": event.isAllDay,
                        "calendar": event.calendar?.title ?? "",
                    ]
                    if let color = event.calendar?.cgColor.flatMap({ UIColor(cgColor: $0) }) { out["color"] = color.hexString }
                    if let location = event.location, !location.isEmpty { out["location"] = location }
                    if let notes = event.notes, !notes.isEmpty { out["notes"] = notes }
                    return out
                }))
            } catch {
                done(.failure(DeviceError(message: "Couldn't read the calendar: \(error.localizedDescription)")))
            }
        }
    }

    // MARK: Health

    private static let healthStore: HKHealthStore? = HKHealthStore.isHealthDataAvailable() ? HKHealthStore() : nil

    private static func quantity(_ name: String) -> (HKQuantityType, HKUnit, cumulative: Bool)? {
        switch name {
        case "steps": (HKQuantityType(.stepCount), .count(), true)
        case "activeEnergy": (HKQuantityType(.activeEnergyBurned), .kilocalorie(), true)
        case "distance": (HKQuantityType(.distanceWalkingRunning), .meter(), true)
        case "flights": (HKQuantityType(.flightsClimbed), .count(), true)
        case "water": (HKQuantityType(.dietaryWater), .literUnit(with: .milli), true)
        case "heartRate": (HKQuantityType(.heartRate), HKUnit.count().unitDivided(by: .minute()), false)
        case "restingHeartRate": (HKQuantityType(.restingHeartRate), HKUnit.count().unitDivided(by: .minute()), false)
        case "bodyMass": (HKQuantityType(.bodyMass), .gramUnit(with: .kilo), false)
        default: nil
        }
    }

    private static func sampleType(_ name: String) -> HKSampleType? {
        switch name {
        case "sleep": HKCategoryType(.sleepAnalysis)
        case "mindful": HKCategoryType(.mindfulSession)
        case "workouts": HKWorkoutType.workoutType()
        default: quantity(name)?.0
        }
    }

    /// The unit each type's values are in, for JS.
    static let healthUnits = ["steps": "count", "activeEnergy": "kcal", "distance": "m", "flights": "count", "water": "mL",
                              "heartRate": "count/min", "restingHeartRate": "count/min", "bodyMass": "kg", "mindful": "min"]

    private func health(_ name: String, _ args: [String: Any], _ done: @escaping Done) {
        let fail = { (message: String) in done(.failure(DeviceError(message: message))) }
        guard let store = Self.healthStore else { return fail("Health data isn't available on this device.") }
        let type = args["type"] as? String ?? ""
        guard let sample = Self.sampleType(type) else {
            return fail("Unknown Health type \"\(type)\": one of \(DeviceCommands.healthTypes.joined(separator: ", "))")
        }
        let writing = name == "healthSave"
        if writing, !DeviceCommands.healthWritable.contains(type) {
            return fail("Apps can save \(DeviceCommands.healthWritable.joined(separator: ", ")) to Health, not \(type).")
        }
        let end = jsDate(args["end"]) ?? Date()
        let start = jsDate(args["start"]) ?? Calendar.current.startOfDay(for: end)
        Task {
            do {
                try await store.requestAuthorization(toShare: writing ? [sample] : [], read: writing ? [] : [sample])
                switch name {
                case "healthSave": done(.success(try await Self.save(store, type: type, args: args)))
                case "healthTotal": done(.success(try await Self.total(store, type: type, start: start, end: end)))
                case "healthDaily": done(.success(try await Self.daily(store, type: type, start: start, end: end)))
                default: done(.success(try await Self.samples(store, type: type, sample: sample, start: start, end: end,
                                                              limit: (args["limit"] as? NSNumber)?.intValue ?? 500)))
                }
            } catch {
                fail("Health: \(error.localizedDescription)")
            }
        }
    }

    private static func total(_ store: HKHealthStore, type: String, start: Date, end: Date) async throws -> Double {
        guard let (quantityType, unit, cumulative) = quantity(type) else { throw DeviceError(message: "healthTotal works with amounts (steps, water…), not \(type)") }
        let descriptor = HKStatisticsQueryDescriptor(
            predicate: .quantitySample(type: quantityType, predicate: HKQuery.predicateForSamples(withStart: start, end: end)),
            options: cumulative ? .cumulativeSum : .discreteAverage)
        let result = try await descriptor.result(for: store)
        return (cumulative ? result?.sumQuantity() : result?.averageQuantity())?.doubleValue(for: unit) ?? 0
    }

    private static func daily(_ store: HKHealthStore, type: String, start: Date, end: Date) async throws -> [[String: Any]] {
        guard let (quantityType, unit, cumulative) = quantity(type) else { throw DeviceError(message: "healthDaily works with amounts (steps, water…), not \(type)") }
        let calendar = Calendar.current
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: quantityType, predicate: HKQuery.predicateForSamples(withStart: start, end: end)),
            options: cumulative ? .cumulativeSum : .discreteAverage,
            anchorDate: calendar.startOfDay(for: start), intervalComponents: DateComponents(day: 1))
        let collection = try await descriptor.result(for: store)
        var days: [[String: Any]] = []
        collection.enumerateStatistics(from: calendar.startOfDay(for: start), to: end) { statistics, _ in
            let value = (cumulative ? statistics.sumQuantity() : statistics.averageQuantity())?.doubleValue(for: unit) ?? 0
            let day = calendar.dateComponents([.year, .month, .day], from: statistics.startDate)
            days.append(["date": String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0), "value": value])
        }
        return days
    }

    private static func samples(_ store: HKHealthStore, type: String, sample: HKSampleType, start: Date, end: Date, limit: Int) async throws -> [[String: Any]] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        func times(_ s: HKSample) -> [String: Any] { ["start": isoString(s.startDate), "end": isoString(s.endDate)] }
        switch type {
        case "workouts":
            let found = try await HKSampleQueryDescriptor(predicates: [.workout(predicate)], sortDescriptors: [SortDescriptor(\HKWorkout.startDate, order: .reverse)], limit: limit).result(for: store)
            return found.map { workout in
                var out = times(workout)
                out["activity"] = workoutName(workout.workoutActivityType)
                out["minutes"] = workout.duration / 60
                if let energy = workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity() { out["energy"] = energy.doubleValue(for: .kilocalorie()) }
                if let distance = workout.totalDistance { out["distance"] = distance.doubleValue(for: .meter()) }
                return out
            }
        case "sleep", "mindful":
            let found = try await HKSampleQueryDescriptor(predicates: [.categorySample(type: sample as! HKCategoryType, predicate: predicate)], sortDescriptors: [SortDescriptor(\HKCategorySample.startDate, order: .reverse)], limit: limit).result(for: store)
            return found.map { item in
                var out = times(item)
                if type == "sleep" {
                    out["stage"] = switch HKCategoryValueSleepAnalysis(rawValue: item.value) {
                    case .inBed: "inBed"
                    case .awake: "awake"
                    case .asleepCore: "core"
                    case .asleepDeep: "deep"
                    case .asleepREM: "rem"
                    default: "asleep"
                    }
                } else {
                    out["value"] = item.endDate.timeIntervalSince(item.startDate) / 60
                }
                return out
            }
        default:
            guard let (quantityType, unit, _) = quantity(type) else { return [] }
            let found = try await HKSampleQueryDescriptor(predicates: [.quantitySample(type: quantityType, predicate: predicate)], sortDescriptors: [SortDescriptor(\HKQuantitySample.startDate, order: .reverse)], limit: limit).result(for: store)
            return found.map { item in
                var out = times(item)
                out["value"] = item.quantity.doubleValue(for: unit)
                return out
            }
        }
    }

    /// `{ type, value, start?, end? }`: water in mL, bodyMass in kg, mindful in minutes (ending now).
    private static func save(_ store: HKHealthStore, type: String, args: [String: Any]) async throws -> Bool {
        guard let value = (args["value"] as? NSNumber)?.doubleValue, value > 0 else { throw DeviceError(message: "healthSave needs a positive value") }
        let end = jsDate(args["end"]) ?? jsDate(args["date"]) ?? Date()
        let object: HKObject
        if type == "mindful" {
            let start = jsDate(args["start"]) ?? end.addingTimeInterval(-value * 60)
            object = HKCategorySample(type: HKCategoryType(.mindfulSession), value: HKCategoryValue.notApplicable.rawValue, start: start, end: end)
        } else {
            guard let (quantityType, unit, _) = quantity(type) else { throw DeviceError(message: "Can't save \(type)") }
            let start = jsDate(args["start"]) ?? end
            object = HKQuantitySample(type: quantityType, quantity: HKQuantity(unit: unit, doubleValue: value), start: start, end: end)
        }
        try await store.save(object)
        return true
    }

    private static func workoutName(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: "running"
        case .walking: "walking"
        case .cycling: "cycling"
        case .swimming: "swimming"
        case .hiking: "hiking"
        case .yoga: "yoga"
        case .traditionalStrengthTraining, .functionalStrengthTraining: "strength"
        case .highIntensityIntervalTraining: "hiit"
        case .dance: "dance"
        case .rowing: "rowing"
        case .elliptical: "elliptical"
        case .pilates: "pilates"
        default: "other"
        }
    }
    #endif
}

#if canImport(UIKit)
/// Pictures loading from the photo picker, from any thread.
private final class ImageBox: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var images: [UIImage?]
    init(count: Int) { images = Array(repeating: nil, count: count) }
    func set(_ index: Int, _ image: UIImage?) { lock.withLock { images[index] = image } }
}

private final class PhotoPickerDelegate: NSObject, PHPickerViewControllerDelegate {
    let done: ([PHPickerResult], PhotoPickerDelegate) -> Void
    init(done: @escaping ([PHPickerResult], PhotoPickerDelegate) -> Void) { self.done = done }
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) { done(results, self) }
}

private final class CameraPickerDelegate: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    let done: (UIImage?, CameraPickerDelegate) -> Void
    init(done: @escaping (UIImage?, CameraPickerDelegate) -> Void) { self.done = done }
    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        done(info[.originalImage] as? UIImage, self)
    }
    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil, self) }
}

private final class ContactPickerDelegate: NSObject, CNContactPickerDelegate {
    let done: (CNContact?, ContactPickerDelegate) -> Void
    init(done: @escaping (CNContact?, ContactPickerDelegate) -> Void) { self.done = done }
    func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) { done(contact, self) }
    func contactPickerDidCancel(_ picker: CNContactPickerViewController) { done(nil, self) }
}

private final class EventEditDelegate: NSObject, EKEventEditViewDelegate {
    let done: (EKEventEditViewAction, EventEditDelegate) -> Void
    init(done: @escaping (EKEventEditViewAction, EventEditDelegate) -> Void) { self.done = done }
    func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) { done(action, self) }
}

private extension UIColor {
    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}
#endif
