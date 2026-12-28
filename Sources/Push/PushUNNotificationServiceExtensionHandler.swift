//
//  PushUNNotificationServiceExtensionHandler.swift
//  RelatedDigitalIOS
//
//  Created by Egemen Gülkılık on 10.02.2022.
//

import Foundation
import UIKit

class PushUNNotificationServiceExtensionHandler {
    
    public static func didReceive(_ bestAttemptContent: UNMutableNotificationContent?
                                  , withContentHandler contentHandler:  @escaping (UNNotificationContent) -> Void) {
        
        PushImageLogger.startNetworkMonitor()
        guard let userInfo = bestAttemptContent?.userInfo, let data = try? JSONSerialization.data(withJSONObject: userInfo, options: []) else { return }
        guard let pushDetail = try? JSONDecoder.init().decode(RDPushMessage.self, from: data) else { return }
        if #available(iOS 15.0, *) {
            bestAttemptContent?.interruptionLevel = .timeSensitive
        }
        
        PushUserDefaultsUtils.savePayload(payload: pushDetail)
        
        if let notifLoginId = PushUserDefaultsUtils.retrieveUserDefaults(userKey: PushKey.notificationLoginIdKey) as? String,
           !notifLoginId.isEmpty {
            PushUserDefaultsUtils.savePayloadWithId(payload: pushDetail, notificationLoginID: notifLoginId)
        } else {
            PushUserDefaultsUtils.savePayload(payload: pushDetail)
        }
        
        if pushDetail.sendDeliver() {
            if let shared = RDPush.shared {
                shared.networkQueue.async {
                    RDPush.emDeliverHandler?.reportDeliver(message: pushDetail)
                }
            }
        }
        
        if pushDetail.isSilent() {
            contentHandler(UNNotificationContent())
            return
        }
        
        // Setup carousel buttons
        if pushDetail.aps?.category == "carousel" {
            UNUNC.current().setNotificationCategories(getCarouselActionCategorySet())
        } else if pushDetail.actions?.count ?? 0 > 0 {
            addActionButtons(pushDetail)
        }
        
        // Setup notification for image/video
        guard let modifiedBestAttemptContent = bestAttemptContent else { return }
        
        if let sound = pushDetail.aps?.sound, sound.count > 0 {
            modifiedBestAttemptContent.sound = UNNotificationSound(named: UNNotificationSoundName(rawValue: sound))
        }
        
        if pushDetail.pushType == "Image" || pushDetail.pushType == "Video" {
            guard let attachmentMedia = pushDetail.mediaUrl, !attachmentMedia.isEmpty else {
                contentHandler(modifiedBestAttemptContent)
                return
            }
            guard let mediaUrl = URL(string: attachmentMedia) else {
                PushImageLogger.report(.content, reason: "mediaUrl is not a valid URL (whitespace or non-encoded characters?)",
                                       url: attachmentMedia, pushId: pushDetail.pushId)
                contentHandler(modifiedBestAttemptContent)
                return
            }
            loadAttachments(mediaUrl: mediaUrl, modifiedBestAttemptContent: modifiedBestAttemptContent, withContentHandler: contentHandler, pushId: pushDetail.pushId)
        } else if pushDetail.pushType == "Text" && pushDetail.actions?.count ?? 0 > 0 {
            let mediaUrl = URL(string: "https://google.com")!
            loadAttachments(mediaUrl: mediaUrl, modifiedBestAttemptContent: modifiedBestAttemptContent, withContentHandler: contentHandler, expectAttachment: false)
            
        } else if pushDetail.pushType == "Text" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                contentHandler(modifiedBestAttemptContent)
            }
        }
    }
    
    @available(iOS 10.0, *)
    static func addActionButtons(_ detail: RDPushMessage) {
        let categoryIdentifier = detail.aps?.category ??  "action_button"
        if let buttons = detail.actions {
            var actionButtons: [UNNotificationAction] = []
            var index = 0
            for button in buttons {
                if #available(iOS 15.0, *) {
                    actionButtons.append(UNNotificationAction(identifier: "action_\(index)",
                                                              title: button.Title ?? "",
                                                              options: [.foreground],icon: UNNotificationActionIcon.init(systemImageName: "\(button.Icon ?? "")")))
                } else {
                    actionButtons.append(UNNotificationAction(identifier: "action_\(index)",
                                                              title: button.Title ?? "",
                                                              options: [.foreground]))
                }
                index+=1
            }
            let actionCategory = UNNotificationCategory(identifier: categoryIdentifier,
                                                        actions: actionButtons,
                                                        intentIdentifiers: [], options: [])

            UNUserNotificationCenter.current().setNotificationCategories([actionCategory])
        }
    }
    
    
    private func openLink() {
        if let url = URL(string: "") {
            UIApplication.shared.open(url)
        }
    }
    
    static func getCarouselActionCategorySet() -> Set<UNNotificationCategory>  {
        let categoryIdentifier = "carousel"
        let carouselNext = UNNotificationAction(identifier: "carousel.next", title: "▶", options: [])
        let carouselPrevious = UNNotificationAction(identifier: "carousel.previous", title: "◀", options: [])
        let carouselCategory = UNNotificationCategory(identifier: categoryIdentifier, actions: [carouselNext, carouselPrevious], intentIdentifiers: [], options: [])
        return [carouselCategory]
    }
    
    static func loadAttachments(mediaUrl: URL,
                                modifiedBestAttemptContent: UNMutableNotificationContent,
                                withContentHandler contentHandler:  @escaping (UNNotificationContent) -> Void,
                                expectAttachment: Bool = true,
                                pushId: String? = nil) {
        let startTime = Date()
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForResource = PushImageLogger.downloadTimeout
        let session = URLSession(configuration: configuration)
        session.downloadTask(
            with: mediaUrl,
            completionHandler: { temporaryLocation, response, error in
                guard expectAttachment else {
                    contentHandler(modifiedBestAttemptContent)
                    return
                }
                let elapsedMs = Int(Date().timeIntervalSince(startTime) * 1000)
                let urlString = mediaUrl.absoluteString
                let report = { (category: PushImageLogger.Category, reason: String, details: [(String, String)]) in
                    PushImageLogger.report(category, reason: reason, url: urlString, pushId: pushId,
                                           details: details + [("elapsedMs", "\(elapsedMs)")])
                }
                if let err = error {
                    report(PushImageLogger.category(for: err), "download failed", PushImageLogger.errorDetails(err))
                    contentHandler(modifiedBestAttemptContent)
                    return
                }
                let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
                let mimeType = response?.mimeType ?? ""
                var fileSize: Int64 = -1
                if let path = temporaryLocation?.path,
                   let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                   let size = attributes[.size] as? Int64 {
                    fileSize = size
                }
                let responseDetails: [(String, String)] = [("httpStatus", "\(statusCode)"),
                                                           ("contentType", mimeType.isEmpty ? "nil" : mimeType),
                                                           ("bytes", "\(fileSize)")]
                if statusCode >= 400 {
                    report(PushImageLogger.category(forHTTPStatus: statusCode), "download returned HTTP \(statusCode)", responseDetails)
                    contentHandler(modifiedBestAttemptContent)
                    return
                }
                guard !mimeType.isEmpty else {
                    report(.content, "response has no content-type, file type cannot be determined", responseDetails)
                    contentHandler(modifiedBestAttemptContent)
                    return
                }
                let fileType = self.determineType(fileType: mimeType)
                if fileType == ".tmp" {
                    report(.content, "unsupported content-type (supported: image/jpeg, image/png, image/gif, video/mp4)", responseDetails)
                    contentHandler(modifiedBestAttemptContent)
                    return
                }
                guard let temporaryLocation = temporaryLocation else {
                    report(.sdkDevice, "download reported success but temporary file is missing", responseDetails)
                    contentHandler(modifiedBestAttemptContent)
                    return
                }
                let fileName = temporaryLocation.lastPathComponent.appending(fileType)
                let temporaryDirectory = URL(fileURLWithPath: NSTemporaryDirectory())
                    .appendingPathComponent(fileName)
                do {
                    try FileManager.default.moveItem(at: temporaryLocation,
                                                     to: temporaryDirectory)
                } catch {
                    report(.sdkDevice, "downloaded file could not be moved", responseDetails + PushImageLogger.errorDetails(error))
                    contentHandler(modifiedBestAttemptContent)
                    return
                }
                do {
                    let attachment = try UNNotificationAttachment(identifier: "",
                                                                  url: temporaryDirectory, options: nil)
                    modifiedBestAttemptContent.attachments = [attachment]
                    contentHandler(modifiedBestAttemptContent)
                    if FileManager.default.fileExists(atPath: temporaryDirectory.path) {
                        try? FileManager.default.removeItem(at: temporaryDirectory)
                    }
                } catch {
                    report(PushImageLogger.category(forAttachmentError: error), "attachment could not be created",
                           responseDetails + PushImageLogger.errorDetails(error))
                    contentHandler(modifiedBestAttemptContent)
                    return
                }
            }).resume()
    }
    
    static func determineType(fileType: String) -> String {
        switch fileType {
        case "video/mp4":
            return ".mp4"
        case "image/jpeg":
            return ".jpg"
        case "image/gif":
            return ".gif"
        case "image/png":
            return ".png"
        default:
            return ".tmp"
        }
    }
    
}
