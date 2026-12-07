import AVKit
import SwiftUI

/// QBB2-18 (TryBox's top bar): the system AirPlay picker, white on the player's glass. Shown only while AVPlayer
/// plays (it sends the picture); VLC would only send the sound.
struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = .white
        v.activeTintColor = UIColor(red: 229 / 255, green: 9 / 255, blue: 20 / 255, alpha: 1)
        v.prioritizesVideoDevices = true
        v.backgroundColor = .clear
        return v
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
