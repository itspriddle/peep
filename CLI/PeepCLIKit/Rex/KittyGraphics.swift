import Foundation

/// The kitty graphics protocol commands `peep rex view` sends (#133). Every value is a number or
/// a shared memory name the app made and `PaneMessage.validate()` checked, base64-encoded as the
/// protocol requires, so nothing from a document reaches the terminal as text.
///
/// Images are transmitted once, from shared memory (`t=s`, which the terminal unlinks after
/// reading), and shown with placements of a source rectangle at natural size (1 image pixel per
/// screen pixel). `q=1` keeps successes quiet; errors still come back as replies.
enum KittyGraphics {
    /// Transmits a `width`×`height` RGBA image from the shared memory object `name` as `imageID`.
    static func transmit(imageID: UInt32, width: Int, height: Int, sharedMemoryName: String) -> String {
        let payload = Data(sharedMemoryName.utf8).base64EncodedString()
        return apc("a=t,q=1,f=32,t=s,i=\(imageID),s=\(width),v=\(height),S=\(width * height * 4)", payload)
    }

    /// Shows rows `sourceTop..<sourceTop + sourceHeight` (full width) of `imageID` with its one
    /// placement, `pixelOffset` pixels below the top of the cell at the cursor. Placing again
    /// moves the placement.
    static func place(imageID: UInt32, width: Int, sourceTop: Int, sourceHeight: Int, pixelOffset: Int) -> String {
        var control = "a=p,q=1,i=\(imageID),p=1,x=0,y=\(sourceTop),w=\(width),h=\(sourceHeight),C=1"
        if pixelOffset > 0 {
            control += ",Y=\(pixelOffset)"
        }
        return apc(control)
    }

    /// Removes `imageID`'s placement and keeps its data, to place it again later.
    static func hide(imageID: UInt32) -> String {
        apc("a=d,q=1,d=i,i=\(imageID),p=1")
    }

    /// Removes `imageID` and frees its data.
    static func delete(imageID: UInt32) -> String {
        apc("a=d,q=1,d=I,i=\(imageID)")
    }

    private static func apc(_ control: String, _ payload: String = "") -> String {
        "\u{1B}_G\(control)\(payload.isEmpty ? "" : ";" + payload)\u{1B}\\"
    }
}
