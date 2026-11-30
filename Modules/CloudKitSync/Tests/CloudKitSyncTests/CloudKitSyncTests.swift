import XCTest
import CloudKit
@testable import CloudKitSync

final class CloudKitSyncTests: XCTestCase {

	func testModifyRecordsErrorTrackerReturnsNilWhenEmpty() {
		let tracker = ModifyRecordsErrorTracker()
		XCTAssertNil(tracker.synthesizedError())
	}

	func testModifyRecordsErrorTrackerReturnsSingleSaveErrorDirectly() {
		let tracker = ModifyRecordsErrorTracker()
		let recordID = CKRecord.ID(recordName: "a|test-article")
		let expectedError = CKError(.invalidArguments)

		tracker.recordSaveError(expectedError, for: recordID)

		let synthesized = tracker.synthesizedError() as? CKError
		XCTAssertEqual(synthesized?.code, .invalidArguments)
	}

	func testModifyRecordsErrorTrackerIgnoresUnknownItemOnDelete() {
		let tracker = ModifyRecordsErrorTracker()
		let recordID = CKRecord.ID(recordName: "a|missing-article")

		tracker.recordDeleteError(CKError(.unknownItem), for: recordID)

		XCTAssertNil(tracker.synthesizedError(ignoreUnknownItemOnDelete: true))
		let strictError = tracker.synthesizedError(ignoreUnknownItemOnDelete: false) as? CKError
		XCTAssertEqual(strictError?.code, .unknownItem)
	}

	func testModifyRecordsErrorTrackerOptionallyIgnoresServerRecordChangedOnSave() {
		let tracker = ModifyRecordsErrorTracker()
		let recordID = CKRecord.ID(recordName: "s|existing-status")

		tracker.recordSaveError(CKError(.serverRecordChanged), for: recordID)

		XCTAssertNil(tracker.synthesizedError(ignoreServerRecordChangedOnSave: true))
		let strictError = tracker.synthesizedError(ignoreServerRecordChangedOnSave: false) as? CKError
		XCTAssertEqual(strictError?.code, .serverRecordChanged)
	}

	func testModifyRecordsErrorTrackerCombinesMultipleErrorsIntoPartialFailureResolvableByZoneResult() {
		let tracker = ModifyRecordsErrorTracker()
		let firstID = CKRecord.ID(recordName: "a|first")
		let secondID = CKRecord.ID(recordName: "a|second")

		tracker.recordSaveError(CKError(.invalidArguments), for: firstID)
		tracker.recordSaveError(CKError(.zoneNotFound), for: secondID)

		let synthesized = tracker.synthesizedError()
		guard let ckError = synthesized as? CKError else {
			XCTFail("Expected CKError")
			return
		}
		XCTAssertEqual(ckError.code, .partialFailure)

		// CloudKitZoneResult should extract zoneNotFound from the partial failure dictionary.
		if case .zoneNotFound = CloudKitZoneResult.resolve(ckError) {
			// expected
		} else {
			XCTFail("Expected CloudKitZoneResult.zoneNotFound")
		}
	}
}
