import Foundation
import UIKit

/// ClassRoom frame artwork (2420x1668, center transparent), embedded as
/// base64 in ClassroomAssetPart1...4 because the GitHub push path is
/// UTF-8 only. Kept at the iPad's native resolution with full color so
/// it does not look like a fake screenshot.
enum ClassroomAsset {
    static let image: UIImage? = {
        let b64 = (ClassroomAssetPart1.chunks
            + ClassroomAssetPart2.chunks
            + ClassroomAssetPart3.chunks
            + ClassroomAssetPart4.chunks).joined()
        guard let data = Data(base64Encoded: b64) else { return nil }
        return UIImage(data: data, scale: 2)
    }()
}
