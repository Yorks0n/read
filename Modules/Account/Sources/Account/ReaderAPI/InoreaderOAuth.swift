//
//  InoreaderOAuth.swift
//  Account
//

import Foundation
import os
import RSWeb
import Secrets

/// Stores and resolves OAuth 2.0 application credentials for Inoreader.
/// Uses built-in `SecretKey` values when present, or user-configured App ID / App Key
/// (synced across devices via iCloud Key-Value Store and iCloud Keychain).
public enum InoreaderOAuthConfiguration {

	public static let defaultRedirectURI = "rillink://auth/inoreader"
	public static let developerPortalURL = URL(string: "https://www.inoreader.com/preferences/developer")!

	private static let appIDDefaultsKey = "nnw.inoreaderOAuthAppID"
	private static let keychainServer = "www.inoreader.com"
	private static let legacyAppKeyUsernamePrefix = "inoreader-oauth-app-secret:"

	public nonisolated static var hasBuiltInCredentials: Bool {
		!SecretKey.inoreaderAppID.isEmpty && !SecretKey.inoreaderAppKey.isEmpty
	}

	public nonisolated static var customAppID: String {
		if let stored = UserDefaults.standard.string(forKey: appIDDefaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines), !stored.isEmpty {
			return stored
		}
		if let synced = NSUbiquitousKeyValueStore.default.string(forKey: appIDDefaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines), !synced.isEmpty {
			UserDefaults.standard.set(synced, forKey: appIDDefaultsKey)
			return synced
		}
		return ""
	}

	public nonisolated static var customAppKey: String {
		let appID = customAppID
		guard !appID.isEmpty else {
			return ""
		}
		let username = legacyAppKeyUsernamePrefix + appID
		guard let creds = try? CredentialsManager.retrieveCredentials(type: .oauthAccessTokenSecret, server: keychainServer, username: username, synchronizable: true) else {
			return ""
		}
		return creds.secret.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	public nonisolated static var clientID: String {
		let custom = customAppID
		if !custom.isEmpty {
			return custom
		}
		return SecretKey.inoreaderAppID
	}

	public nonisolated static var clientSecret: String {
		let custom = customAppKey
		if !custom.isEmpty {
			return custom
		}
		return SecretKey.inoreaderAppKey
	}

	public nonisolated static var isConfigured: Bool {
		!clientID.isEmpty && !clientSecret.isEmpty
	}

	public static func saveCustomCredentials(appID: String, appKey: String) throws {
		let cleanedID = appID.trimmingCharacters(in: .whitespacesAndNewlines)
		let cleanedKey = appKey.trimmingCharacters(in: .whitespacesAndNewlines)

		guard !cleanedID.isEmpty, !cleanedKey.isEmpty else {
			throw ReaderAPIAccountDelegateError.missingInoreaderAppCredentials
		}

		let previousID = customAppID
		if !previousID.isEmpty && previousID != cleanedID {
			try? CredentialsManager.removeCredentials(
				type: .oauthAccessTokenSecret,
				server: keychainServer,
				username: legacyAppKeyUsernamePrefix + previousID,
				synchronizable: true
			)
		}

		UserDefaults.standard.set(cleanedID, forKey: appIDDefaultsKey)
		NSUbiquitousKeyValueStore.default.set(cleanedID, forKey: appIDDefaultsKey)

		let credentials = Credentials(
			type: .oauthAccessTokenSecret,
			username: legacyAppKeyUsernamePrefix + cleanedID,
			secret: cleanedKey
		)
		try CredentialsManager.storeCredentials(credentials, server: keychainServer, synchronizable: true)
	}

	public nonisolated static func currentOAuthClient() -> OAuthAuthorizationClient {
		OAuthAuthorizationClient(
			id: clientID,
			redirectURI: defaultRedirectURI,
			secret: clientSecret
		)
	}
}

nonisolated public struct InoreaderOAuthTokenResponse: Decodable, OAuthAccessTokenResponse, Sendable {
	public let accessToken: String
	public let tokenType: String
	public let expiresIn: Int
	public let refreshToken: String?
	public let scope: String?
}

nonisolated public struct InoreaderUserInfoResponse: Decodable, Sendable {
	public let userId: String?
	public let userName: String?
	public let userEmail: String?

	public var preferredAccountUsername: String {
		if let userEmail = userEmail?.trimmingCharacters(in: .whitespacesAndNewlines), !userEmail.isEmpty {
			return userEmail
		}
		if let userName = userName?.trimmingCharacters(in: .whitespacesAndNewlines), !userName.isEmpty {
			return userName
		}
		if let userId = userId?.trimmingCharacters(in: .whitespacesAndNewlines), !userId.isEmpty {
			return userId
		}
		return "inoreader"
	}
}

extension ReaderAPIAccountDelegate: OAuthAuthorizationGranting {

	private static let inoreaderOAuthScope = "read write"

	@MainActor static func oauthAuthorizationCodeGrantRequest(state: String) -> URLRequest {
		let client = InoreaderOAuthConfiguration.currentOAuthClient()
		let authorizationRequest = OAuthAuthorizationRequest(
			clientID: client.id,
			redirectURI: client.redirectURI,
			scope: inoreaderOAuthScope,
			state: state
		)
		return ReaderAPICaller.inoreaderAuthorizationCodeURLRequest(for: authorizationRequest)
	}

	@MainActor static func requestOAuthAccessToken(with response: OAuthAuthorizationResponse) async throws -> OAuthAuthorizationGrant {
		let client = InoreaderOAuthConfiguration.currentOAuthClient()
		guard !client.id.isEmpty && !client.secret.isEmpty else {
			throw ReaderAPIAccountDelegateError.missingInoreaderAppCredentials
		}

		let logger = Logger(subsystem: Logger.nnwSubsystem, category: "InoreaderOAuth")
		let caller = ReaderAPICaller(logger: logger)
		caller.variant = .inoreader

		let tokenResponse = try await caller.requestInoreaderOAuthAccessToken(code: response.code, client: client)
		let userInfo = try? await caller.retrieveInoreaderUserInfo(accessToken: tokenResponse.accessToken)
		let username = userInfo?.preferredAccountUsername ?? "inoreader"

		let accessToken = Credentials(type: .oauthAccessToken, username: username, secret: tokenResponse.accessToken)
		let refreshToken: Credentials? = tokenResponse.refreshToken.map {
			Credentials(type: .oauthRefreshToken, username: username, secret: $0)
		}
		return OAuthAuthorizationGrant(accessToken: accessToken, refreshToken: refreshToken)
	}
}

extension ReaderAPICaller {

	static func inoreaderAuthorizationCodeURLRequest(for request: OAuthAuthorizationRequest) -> URLRequest {
		var components = URLComponents(string: ReaderAPIVariant.inoreader.host)!
		components.path = "/oauth2/auth"
		components.queryItems = request.queryItems
		return URLRequest(url: components.url!)
	}

	func requestInoreaderOAuthAccessToken(code: String, client: OAuthAuthorizationClient) async throws -> InoreaderOAuthTokenResponse {
		try await postInoreaderOAuthTokenRequest(parameters: [
			("code", code),
			("redirect_uri", client.redirectURI),
			("client_id", client.id),
			("client_secret", client.secret),
			("scope", ""),
			("grant_type", "authorization_code")
		])
	}

	func refreshInoreaderOAuthAccessToken(refreshToken: String, client: OAuthAuthorizationClient) async throws -> InoreaderOAuthTokenResponse {
		try await postInoreaderOAuthTokenRequest(parameters: [
			("client_id", client.id),
			("client_secret", client.secret),
			("grant_type", "refresh_token"),
			("refresh_token", refreshToken)
		])
	}

	func retrieveInoreaderUserInfo(accessToken: String) async throws -> InoreaderUserInfoResponse {
		let url = URL(string: ReaderAPIVariant.inoreader.host)!.appendingPathComponent("/reader/api/0/user-info")
		var request = URLRequest(url: url)
		request.setValue("Bearer \(accessToken)", forHTTPHeaderField: HTTPRequestHeader.authorization)

		let (_, userInfo) = try await session.send(request: request, resultType: InoreaderUserInfoResponse.self)
		guard let userInfo else {
			throw WebserviceError.noData
		}
		return userInfo
	}

	private func postInoreaderOAuthTokenRequest(parameters: [(String, String)]) async throws -> InoreaderOAuthTokenResponse {
		let url = URL(string: ReaderAPIVariant.inoreader.host)!.appendingPathComponent("/oauth2/token")
		var request = URLRequest(url: url)
		request.httpMethod = "POST"
		request.setValue(MimeType.formURLEncoded, forHTTPHeaderField: "Content-Type")
		request.setValue("application/json", forHTTPHeaderField: "Accept")

		let encodedBody = Self.formURLEncode(parameters)
		request.httpBody = Data(encodedBody.utf8)

		let (_, tokenResponse) = try await session.send(
			request: request,
			resultType: InoreaderOAuthTokenResponse.self,
			keyDecoding: .convertFromSnakeCase
		)
		guard let tokenResponse else {
			throw WebserviceError.noData
		}
		return tokenResponse
	}

	private static func formURLEncode(_ parameters: [(String, String)]) -> String {
		var allowed = CharacterSet.alphanumerics
		allowed.insert(charactersIn: "-._~")
		return parameters.map { key, value in
			let encodedKey = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
			let encodedValue = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
			return "\(encodedKey)=\(encodedValue)"
		}.joined(separator: "&")
	}
}
