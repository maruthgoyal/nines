import Foundation

/// Who made quilts like this, and what to look at in theirs. Everything here is on the page it links to, or on one named beside it.
/// These are real people, so change a fact only with a source for the new one.
struct QuiltStory: Equatable {
    /// One line, under the finished quilt.
    var lead: String
    var text: String
    /// What to look for in the one they sewed.
    var look: String
    /// Where to see a real one.
    var place: String, link: URL

    private init(_ lead: String, _ text: String, look: String, at place: String, _ link: String) {
        (self.lead, self.text, self.look, self.place, self.link) = (lead, text, look, place, URL(string: link)!)
    }

    /// By the design's name.
    static let all: [String: QuiltStory] = [
        // Also metmuseum.org/art/collection/search/13890, for the cloth.
        "Bars": .init("Plain bars of solid cloth, an Amish classic.",
                      "Amish women made quilts from solid cloth, in the colors their faith allowed. The detail is in the sewing. On one from the early 1900s, cables run down the blue bars and chevrons down the burgundy ones.",
                      look: "The bars aren't quite the same width. Each one is a day.",
                      at: "the Smithsonian", "https://si.edu/object/1900-1925-amish-bars-quilt:nmah_556193"),
        // Also soulsgrowndeep.org/gees-bend-quiltmakers, for the work clothes.
        "Housetop": .init("The favorite pattern of the quilters of Gee's Bend, Alabama.",
                          "Women in Gee's Bend have handed quilting down since the 1800s. It began as a way to keep warm in unheated homes, and for generations the cloth was worn-out work clothes. Lutisha Pettway sewed the one linked here around 1955.",
                          look: "Start at the middle patch and follow the strips around it.",
                          at: "Souls Grown Deep", "https://soulsgrowndeep.org/node/1701"),
        "My way": .init("What Gee's Bend, Alabama calls a quilt you make up as you go.",
                        "The quilter starts from a basic form, then trusts her own eye for the shapes and colors. That eye has been handed down in Gee's Bend from one generation to the next.",
                        look: "The seams don't line up from one column to the next.",
                        at: "Souls Grown Deep", "https://www.soulsgrowndeep.org/gees-bend-quiltmakers"),
        "Bricklayer": .init("Gee's Bend's own name for the pattern called Courthouse Steps.",
                            "It's usually sewn as many small blocks. Around 1950, Aolar Carson Mosely of Gee's Bend, Alabama took a single block and made it the whole quilt, in cotton, twill and corduroy.",
                            look: "Dark steps come in from the top and bottom, and light ones from the sides.",
                            at: "Souls Grown Deep", "https://www.soulsgrowndeep.org/node/1963"),
        // Also barbarabrackman.blogspot.com/2022/04/flying-geese-wild-goose-chase.html, for the dates and the other name.
        "Flying geese": .init("Every triangle is a goose.",
                              "American quilters took this one up around 1840, when printed cotton became plentiful. It's also known as Wild Goose Chase. The Met's has small brown and red prints, with rows of rose-vine chintz between.",
                              look: "Two flocks fly up, and the one in the middle flies down.",
                              at: "the Met", "https://www.metmuseum.org/art/collection/search/13881"),
        "Boro": .init("Japanese cloth, mended and handed down.",
                      "Boro comes from boroboro, tattered or repaired. In the 1800s and early 1900s, poor families in the countryside patched clothes and bedding again and again to keep them in use. Behind it is mottainai, a feeling of regret about waste.",
                      look: "Rows of running stitch, called sashiko, hold every patch down.",
                      at: "the V&A", "https://www.vam.ac.uk/articles/make-your-own-japanese-boro-bag"),
        // Also worldquilts.quiltstudy.org/1971story/node/6440, for the everyday use.
        "Square in a square": .init("A simple pattern that never sits still.",
                                    "Quilts like this were made for everyday beds, and often nobody wrote down who made them. The one linked here was sewn around 1900, probably in Pennsylvania, from the small prints of the day.",
                                    look: "The corners of each square touch the sides of the next one out.",
                                    at: "the International Quilt Museum", "https://internationalquiltmuseum.org/node/679"),
        "Streak of lightning": .init("Plain blocks, set so they crackle.",
                                     "Someone in Pennsylvania sewed one around the 1850s from nothing but red and green blocks, with a sawtooth border. Their name is lost, but the quilt isn't.",
                                     look: "Follow one bolt from edge to edge. It's six days long.",
                                     at: "the Virginia Quilt Museum", "https://hub.catalogit.app/the-virginia-quilt-museum/folder/entry/594f1bd0-f845-11ea-97bb-bff053e39533"),
        // Also barbarabrackman.blogspot.com/2022/05/stacks-of-rectangles-plain-fancy.html, for the name.
        "Coins": .init("Leftover cloth, stacked like coins.",
                       "The full name is Chinese Coins, after coins threaded in a stack through the holes in their middles. Amish quilters pieced them from leftover bits of cloth. The one linked here is from about 1930 to 1950, possibly from Ohio.",
                       look: "Some coins are thick and some are thin, the way scraps are.",
                       at: "World Quilts", "https://worldquilts.quiltstudy.org/amishstory/node/6337"),
        // Also artsandculture.google.com/story/cQVxUX3HTiyqqA, for the date.
        "Half log cabin": .init("A Gee's Bend housetop that grows out of one corner.",
                                "Quilters in Gee's Bend, Alabama were sewing these by about 1940. In the 1950s Lucy P. Pettway set nine of them side by side, in red, black and cream.",
                                look: "Every two strips make an L around the last one.",
                                at: "the National Gallery of Art", "https://www.nga.gov/artworks/222422-housetop-nine-block-half-log-cabin-variation"),
        "Thousand pyramids": .init("Dark triangles one way, light ones the other.",
                                   "Some quilters gave themselves a challenge: one shape, and a different cloth for every piece. Those are called charm quilts. The maker of the one linked here seems to have managed it, around 1890.",
                                   look: "The dark pyramids stand, and the light ones hang between them.",
                                   at: "the Fenimore Art Museum", "https://collections.fenimoreart.org/objects/4693/thousand-pyramids-charm-quilt"),
        "Nine patch": .init("Rebecca Davis sewed hers around 1846.",
                            "She used mostly printed cotton from England. Everything in her quilt mirrors around the middle except the two outermost rows. She may have run out of cloth.",
                            look: "Each block is nine small squares, and five of them are days.",
                            at: "the Met", "https://www.metmuseum.org/art/collection/search/13905"),
        // The hearth is from huntington.org/object-story-log-cabin-light-and-dark-quilt.
        "Log cabin": .init("The middle of each block stands for the hearth.",
                           "The strips are laid around it like logs, light on one side and dark on the other. The Met's was sewn around 1865, possibly in Pennsylvania, mostly from printed wool. Its maker's name wasn't recorded.",
                           look: "Find the nine red hearths, with light and shadow around each one.",
                           at: "the Met", "https://www.metmuseum.org/art/collection/search/13894"),
        "Sunshine and shadow": .init("Amish rings of small squares, from dark to light and back.",
                                     "This became a favorite among the Amish of Lancaster County, Pennsylvania in the 1920s. People often say it's about the good and hard times in a life. Nobody has shown that the Amish meant that, but you may see it in your year.",
                                     look: "One patch in the middle and thirteen rings around it make exactly 365 days.",
                                     at: "the Met", "https://www.metmuseum.org/art/collection/search/13890"),
    ]
}
