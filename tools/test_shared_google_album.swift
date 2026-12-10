import Foundation

@main
struct SharedGoogleAlbumTests {
    static func main() async throws {
        let fixture = #"""
        <script>AF_initDataCallback({key:'ds:0', data:[], sideChannel:{}});</script>
        <script>AF_initDataCallback({key: 'ds:1', hash: '1', data:[
            null, [
                ["AF1Qip-video", ["https://lh3.googleusercontent.com/pw/movie", 1920, 1080],
                    1696152201000, null, null, null, null, null, null, {"76647426":[9833]}],
                ["AF1Qip-photo", ["https://lh3.googleusercontent.com/pw/picture", 3000, 4000], 1535348376000],
                ["AF1Qip-photo", ["https://lh3.googleusercontent.com/pw/picture", 3000, 4000], 1535348376000],
                ["AF1Qip-missing", ["https://lh3.googleusercontent.com/picture2", null, 0], true],
                ["AF1Qip-untrusted", ["https://lh3.googleusercontent.com.example.org/pw/photo", 2, 3], 5],
                ["AF1Qip-presized", ["https://lh3.googleusercontent.com/pw/picture=w5", 2, 3], 6]
            ], "next-page"
        ], sideChannel: {}});</script>
        """#
        let album = try SharedGoogleAlbum.parse(fixture)
        require(album.items.map(\.id) == ["AF1Qip-missing", "AF1Qip-photo", "AF1Qip-video"], "sort, validity and deduplication")
        require(album.hasMore && album.skippedItems == 2, "pagination marker and skipped rows")
        require(album.items[0].date == nil && album.items[0].ratio == 1, "fallback metadata")
        let photo = album.items[1]
        require(photo.date?.timeIntervalSince1970 == 1_535_348_376, "capture date")
        require(photo.ratio == 0.75 && !photo.isVideo && photo.videoURL == nil, "photo metadata")
        require(photo.imageURL(maxDimension: 512).absoluteString.hasSuffix("/picture=w512-h512"), "thumbnail sizing")
        let video = album.items[2]
        require(video.isVideo && video.durationMs == 9833, "video metadata")
        require(video.videoURL?.absoluteString.hasSuffix("/movie=dv") == true, "video URL")
        let lastPage = try SharedGoogleAlbum.parse(fixture.replacingOccurrences(of: #""next-page""#, with: "null"))
        require(!lastPage.hasMore, "final page")
        do {
            _ = try SharedGoogleAlbum.parse("<html>Album missing</html>")
            fatalError("Unrecognized markup was accepted")
        } catch SharedGoogleAlbum.ReadError.formatChanged {}
        for value in ["https://photos.app.goo.gl/example", " https://photos.google.com/share/AF1Qip-example?key=example_key\n"] {
            require(SharedGoogleAlbum.shareURL(value) != nil, "valid link")
        }
        for value in ["https://photos.google.com/share/id", "http://photos.app.goo.gl/id",
                      "https://photos.app.goo.gl.example.net/id", "https://user@photos.app.goo.gl/id",
                      "https://photos.google.com:443/share/id?key=abc", "https://photos.google.com/share/id?key=a%2Fb",
                      "https://photos.google.com/album/id?key=abc", "file:///share/id?key=abc"] {
            require(SharedGoogleAlbum.shareURL(value) == nil, "invalid link")
        }
        print("Shared album fixture checks passed")

        for argument in CommandLine.arguments.dropFirst() {
            let result: SharedGoogleAlbum
            if argument.hasPrefix("https://") {
                result = try await SharedGoogleAlbum.load(argument)
            } else {
                let html = try String(contentsOfFile: argument, encoding: .utf8)
                result = try SharedGoogleAlbum.parse(html)
            }
            let videos = result.items.filter(\.isVideo).count
            print("Shared album sample: \(result.items.count - videos) photos, \(videos) videos, \(result.skippedItems) skipped")
        }
    }

    private static func require(_ test: @autoclosure () -> Bool, _ label: String) {
        if !test() { fatalError("Failed: \(label)") }
    }
}
