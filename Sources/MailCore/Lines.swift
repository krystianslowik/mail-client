import Foundation

extension String {
    /// Mail ends its lines with CR LF, which Swift takes for one character that is not "\n".
    var unixLines: String {
        utf8.contains(13) ? replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n") : self
    }
}
