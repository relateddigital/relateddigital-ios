//
//  PushCarouselCell.swift
//  RelatedDigitalIOS
//
//  Created by Egemen on 14.02.2022.
//

import UIKit

class PushCarouselCell: UICollectionViewCell {

    @IBOutlet weak var imageView: UIImageView!
    @IBOutlet weak var title: UILabel!
    @IBOutlet weak var content: UILabel!

    // Cells are reused while paging, so each failing URL is reported once per process.
    // Accessed only on the main thread.
    private static var reportedFailedUrls = Set<String>()

    func setupCell(imageUrl: String?, title: String?, content: String?) {
        self.title.text = title
        self.content.text = content
        guard let imageUrl = imageUrl, !imageUrl.isEmpty else { return }
        guard let url = URL(string: imageUrl) else {
            PushCarouselCell.reportImageFailure(.content, "carousel image URL is not a valid URL", imageUrl: imageUrl)
            return
        }
        let startTime = Date()
        let task = URLSession.shared.dataTask(with: url, completionHandler: { (data, response, error) in
            let elapsed = ("elapsedMs", "\(Int(Date().timeIntervalSince(startTime) * 1000))")
            if let error = error {
                PushCarouselCell.reportImageFailure(PushImageLogger.category(for: error), "carousel image download failed",
                                                    imageUrl: imageUrl, details: PushImageLogger.errorDetails(error) + [elapsed])
                return
            }
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
            let responseDetails = [("httpStatus", "\(statusCode)"),
                                   ("contentType", response?.mimeType ?? "nil"),
                                   ("bytes", "\(data?.count ?? -1)"),
                                   elapsed]
            if statusCode >= 400 {
                PushCarouselCell.reportImageFailure(PushImageLogger.category(forHTTPStatus: statusCode),
                                                    "carousel image download returned HTTP \(statusCode)",
                                                    imageUrl: imageUrl, details: responseDetails)
                return
            }
            guard let unwrappedData = data, let image = UIImage(data: unwrappedData) else {
                PushCarouselCell.reportImageFailure(.content, "carousel image data could not be decoded",
                                                    imageUrl: imageUrl, details: responseDetails)
                return
            }
            DispatchQueue.main.async {
                self.imageView.image = image
            }
        })
        task.resume()
    }

    private static func reportImageFailure(_ category: PushImageLogger.Category, _ reason: String,
                                           imageUrl: String, details: [(String, String)] = []) {
        DispatchQueue.main.async {
            guard reportedFailedUrls.insert(imageUrl).inserted else { return }
            PushImageLogger.report(category, reason: reason, url: imageUrl, pushId: nil,
                                   details: [("source", "carousel")] + details)
        }
    }
    
}
