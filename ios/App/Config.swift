import Foundation

/// The same database and public key as the website's config.js.
/// The key is meant to be public: the database only lets the two listed emails in.
enum Config {
    static let url = URL(string: "https://uezjugvewbduzraraoqj.supabase.co")!
    static let key = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InVlemp1Z3Zld2JkdXpyYXJhb3FqIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTcxMTk0OTgsImV4cCI6MjExMjY5NTQ5OH0.dwmnHv2HwY_V9u06HI3wX8x1txSBPnVPkdJO6ceWKfk"

    /// Automated tests point the app at a throwaway server. Not possible in the released app.
    static var testServer: URL? {
        #if DEBUG
        ProcessInfo.processInfo.environment["TEST_SERVER"].flatMap(URL.init(string:))
        #else
        nil
        #endif
    }
}
