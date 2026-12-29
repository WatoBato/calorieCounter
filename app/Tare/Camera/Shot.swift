import CalorieCore
import ImageIO
import PhotosUI
import SwiftUI

/// Pictures of one meal, ready to send. `image` is the first, for the screen.
struct Shot {
    let photos: [MealPhoto]
    let image: UIImage

    /// Nil when none of them can be opened.
    init?(_ pictures: [Data]) async {
        var small: [Data] = []
        for picture in pictures {
            if let jpeg = await smallJpeg(picture) { small.append(jpeg) }
        }
        guard let first = small.first, let image = UIImage(data: first) else { return nil }
        self.image = image
        photos = small.map { MealPhoto(data: $0, mediaType: .jpeg) }
    }

    init?(_ items: [PhotosPickerItem]) async {
        var pictures: [Data] = []
        for item in items {
            if let picture = try? await item.loadTransferable(type: Data.self) { pictures.append(picture) }
        }
        await self.init(pictures)
    }
}

/// An upright JPEG of at most 2000 pixels on the long side, without the place it was taken. Nil when the data is no picture.
@concurrent func smallJpeg(_ picture: Data) async -> Data? {
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: 2000,
    ]
    guard let source = CGImageSourceCreateWithData(picture as CFData, nil),
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return nil }
    return UIImage(cgImage: image).jpegData(compressionQuality: 0.8)
}
