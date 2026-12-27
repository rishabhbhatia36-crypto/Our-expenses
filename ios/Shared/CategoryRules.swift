// Made by tools/make-assets.js from the website's list. Don't edit by hand.
enum CategoryRules {
    /// The first pattern found in a category's name decides its icon.
    static let all: [(pattern: String, icon: String)] = [
        ("grocer|supermarket", "cat-groceries"),
        ("eating|restaurant|food|lunch|dinner", "cat-eating"),
        ("drink|bar|coffee", "cat-drinks"),
        ("layover|hotel", "cat-hotel"),
        ("shopping", "cat-shopping"),
        ("cloth", "cat-clothes"),
        ("subscri", "cat-subscriptions"),
        ("telecom|phone|internet|mobile", "cat-phone"),
        ("health|medic|well", "cat-health"),
        ("transport|car|taxi|fuel|petrol", "cat-car"),
        ("travel|flight|holiday", "cat-travel"),
        ("gift", "cat-gift"),
        ("baby|kid|child", "cat-baby"),
        ("charlie", "cat-sparkle"),
        ("bill|rent|util", "cat-bill"),
        ("home|house", "cat-home"),
        ("school|educ|course", "cat-school"),
        ("gym|sport|fitness", "cat-gym"),
    ]
}
