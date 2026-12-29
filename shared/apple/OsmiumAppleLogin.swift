import AuthenticationServices
#if os(iOS)
import Flutter
import UIKit
#else
import Cocoa
import FlutterMacOS
#endif

final class OsmiumAppleLogin: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
  static var isAvailable: Bool {
    Bundle.main.object(forInfoDictionaryKey: "OsmiumAppleSignIn") as? Bool == true
  }

  private var presentationWindow: ASPresentationAnchor?
  private var controller: ASAuthorizationController?
  private var completion: FlutterResult?
  private var expectedState: String?

  func start(_ arguments: [String: Any]?, window: ASPresentationAnchor?, result: @escaping FlutterResult) {
    guard Self.isAvailable, controller == nil, let window,
          let state = arguments?["state"] as? String, (16...128).contains(state.utf8.count),
          let nonce = arguments?["nonce"] as? String, nonce.utf8.count == 43 else {
      result(FlutterError(code: "apple_unavailable", message: nil, details: nil))
      return
    }
    let request = ASAuthorizationAppleIDProvider().createRequest()
    request.nonce = nonce
    request.state = state
    let authorization = ASAuthorizationController(authorizationRequests: [request])
    presentationWindow = window
    controller = authorization
    completion = result
    expectedState = state
    authorization.delegate = self
    authorization.presentationContextProvider = self
    authorization.performRequests()
  }

  func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
    presentationWindow ?? ASPresentationAnchor()
  }

  func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
    guard controller === self.controller else { return }
    guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
          credential.state == expectedState,
          let rawCode = credential.authorizationCode, let code = String(data: rawCode, encoding: .utf8),
          let rawToken = credential.identityToken, let token = String(data: rawToken, encoding: .utf8),
          !code.isEmpty, !token.isEmpty else {
      finish(FlutterError(code: "apple_invalid", message: nil, details: nil))
      return
    }
    finish(["code": code, "id_token": token])
  }

  func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
    guard controller === self.controller else { return }
    if (error as? ASAuthorizationError)?.code == .canceled {
      finish(nil)
    } else {
      finish(FlutterError(code: "apple_failed", message: nil, details: nil))
    }
  }

  private func finish(_ value: Any?) {
    let callback = completion
    completion = nil
    expectedState = nil
    controller = nil
    presentationWindow = nil
    callback?(value)
  }
}
