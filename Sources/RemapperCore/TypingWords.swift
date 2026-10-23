import Foundation

/// About a thousand everyday English words for the typing test, written for Perch (no third-party list). Lower case letters only, plain and neutral.
/// They are kept in ten small arrays so the file is easy to extend or check a piece at a time.
public enum TypingWords {
    public static let all: [String] = chunk1 + chunk2 + chunk3 + chunk4 + chunk5 + chunk6 + chunk7 + chunk8 + chunk9 + chunk10

    static let chunk1: [String] = [
        "the", "of", "and", "to", "in", "is", "you", "that", "it", "he", "was", "for", "on", "are", "as", "with", "his", "they", "at", "be",
        "this", "have", "from", "or", "one", "had", "by", "word", "but", "not", "what", "all", "were", "we", "when", "your", "can", "said", "there", "use",
        "each", "which", "she", "do", "how", "their", "if", "will", "up", "other", "about", "out", "many", "then", "them", "these", "so", "some", "her", "would",
        "make", "like", "him", "into", "time", "has", "look", "two", "more", "write", "go", "see", "number", "no", "way", "could", "people", "my", "than", "first",
        "water", "been", "call", "who", "oil", "its", "now", "find", "long", "down", "day", "did", "get", "come", "made", "may", "part", "over", "new", "sound",
    ]

    static let chunk2: [String] = [
        "take", "only", "little", "work", "know", "place", "year", "live", "back", "give", "most", "very", "after", "thing", "our", "just", "name", "good", "sentence", "man",
        "think", "say", "great", "where", "help", "through", "much", "before", "line", "right", "too", "mean", "old", "any", "same", "tell", "boy", "follow", "came", "want",
        "show", "also", "around", "form", "three", "small", "set", "put", "end", "does", "another", "well", "large", "must", "big", "even", "such", "because", "turn", "here",
        "why", "ask", "went", "men", "read", "need", "land", "different", "home", "us", "move", "try", "kind", "hand", "picture", "again", "change", "off", "play", "spell",
        "air", "away", "animal", "house", "point", "page", "letter", "mother", "answer", "found", "study", "still", "learn", "should", "world", "high", "every", "near", "add", "food",
    ]

    static let chunk3: [String] = [
        "between", "own", "below", "country", "plant", "last", "school", "father", "keep", "tree", "never", "start", "city", "earth", "eye", "light", "thought", "head", "under", "story",
        "saw", "left", "gone","few", "while", "along", "might", "close", "something", "seem", "next", "hard", "open", "example", "begin", "life", "always", "those", "both", "paper",
        "together", "got", "group", "often", "run", "important", "until", "children", "side", "feet", "car", "mile", "night", "walk", "white", "sea", "began", "grow", "took", "river",
        "four", "carry", "state", "once", "book", "hear", "stop", "without", "second", "later", "miss", "idea", "enough", "eat", "face", "watch", "far", "real", "almost", "let",
        "above", "girl", "sometimes", "mountain", "cut", "young", "talk", "soon", "list", "song", "being", "leave", "family", "body", "music", "color", "stand", "sun", "question", "fish",
    ]

    static let chunk4: [String] = [
        "area", "mark", "horse", "birds", "problem", "complete", "room", "knew", "since", "ever", "piece", "told", "usually", "friends", "easy", "heard", "order", "red", "door", "sure",
        "become", "top", "ship", "across", "today", "during", "short", "better", "best", "however", "low", "hours", "black", "products", "happened", "whole", "measure", "remember", "early", "waves",
        "reached", "listen", "wind", "rock", "space", "covered", "fast", "several", "hold", "himself", "toward", "five", "step", "morning", "passed", "vowel", "true", "hundred", "against", "pattern",
        "numeral", "table", "north", "slowly", "money", "map", "farm", "pulled", "draw", "voice", "seen", "cold", "cried", "plan", "notice", "south", "sing", "war", "ground", "fall",
        "king", "town", "unit", "figure", "certain", "field", "travel", "wood", "fire", "upon", "done", "english", "road", "half", "ten", "fly", "gave", "box", "finally", "wait",
    ]

    static let chunk5: [String] = [
        "wonder", "ready", "stay", "green", "build", "hot", "bank", "winter", "garden", "market", "bridge", "window", "kitchen", "street", "corner", "coffee", "bread", "cheese", "apple", "orange",
        "lemon", "butter", "sugar", "salt", "dinner", "lunch", "breakfast", "plate", "spoon", "bottle", "glass", "chair", "bed", "pillow", "blanket", "mirror", "carpet", "shelf", "lamp", "clock",
        "phone", "screen", "keyboard", "mouse", "cable", "battery", "button", "switch", "signal", "network", "server", "file", "folder", "email", "message", "blossom", "package", "ticket", "card", "bag",
        "pocket", "wallet", "key", "lock", "gate", "fence", "wall", "floor", "roof", "stairs", "hall", "office", "shop", "store", "station", "airport", "train", "bus", "bike", "truck",
        "boat", "plane", "engine", "wheel", "tire", "pebble", "path", "trail", "park", "beach", "island", "lake", "valley", "hill", "forest", "desert", "meadow", "stream", "cloud", "rain",
    ]

    static let chunk6: [String] = [
        "snow", "storm", "breeze", "sunny", "cloudy", "windy", "warm", "cool", "dry", "wet", "season", "spring", "summer", "autumn", "monday", "tuesday", "friday", "weekend", "holiday", "birthday",
        "minute", "moment", "hour", "week", "month", "decade", "century", "past", "future", "present", "yesterday", "tomorrow", "evening", "noon", "midnight", "dawn", "sunset", "sunrise", "daily", "yearly",
        "happy", "gentle", "quiet", "loud", "bright", "dark", "clean", "simple", "clear", "fresh", "smooth", "rough", "soft", "sharp", "heavy", "ribbon", "thin", "thick", "wide", "narrow",
        "deep", "shallow", "round", "square", "flat", "steep", "tall", "tiny", "huge", "giant", "famous", "special", "common", "rare", "strange", "usual", "perfect", "proper", "polite", "anchor",
        "brave", "calm", "clever", "curious", "eager", "honest", "humble", "lively", "lucky", "patient", "proud", "silly", "smart", "steady", "sweet", "warmth", "wise", "witty", "cheerful", "friendly",
    ]

    static let chunk7: [String] = [
        "arrive", "attend", "borrow", "bring", "lantern", "catch", "choose", "climb", "collect", "cook", "count", "create", "dance", "decide", "deliver", "describe", "discover", "drink", "drive", "enjoy",
        "enter", "explain", "explore", "fill", "finish", "fix", "fold", "forget", "gather", "greet", "guess", "handle", "hang", "hope", "imagine", "invite", "join", "jump", "laugh", "lend",
        "lift", "load", "manage", "meet", "mend", "mix", "pasture", "offer", "paint", "pass", "pick", "canyon", "polish", "pour", "practice", "prepare", "press", "promise", "protect", "pull",
        "push", "reach", "record", "relax", "repair", "repeat", "reply", "rest", "return", "ride", "rise", "roll", "save", "search", "select", "send", "serve", "share", "shine", "sit",
        "sleep", "slide", "smile", "solve", "sort", "spend", "spread", "stir", "stretch", "swim", "taste", "teach", "test", "throw", "touch", "trade", "harbour", "trust", "visit", "wash",
    ]

    static let chunk8: [String] = [
        "teacher", "student", "doctor", "farmer", "driver", "baker", "painter", "singer", "writer", "reader", "player", "worker", "leader", "member", "guest", "neighbour", "stranger", "visitor", "captain", "manager",
        "brother", "sister", "uncle", "aunt", "cousin", "parent", "baby", "friend", "partner", "couple", "crowd", "team", "class", "club", "party", "village", "nation", "language", "culture", "custom",
        "history", "science", "nature", "energy", "power", "motion", "speed", "force", "weight", "length", "height", "depth", "width", "volume", "size", "shape", "level", "angle", "edge", "surface",
        "metal", "stone", "sand", "clay", "compass", "cloth", "wool", "cotton", "leather", "plastic", "rubber", "velvet", "wire", "rope", "string", "thread", "needle", "brush", "tool", "hammer",
        "ladder", "bucket", "basket", "barrel", "jar", "tray", "bowl", "cup", "pan", "kettle", "knife", "fork", "towel", "soap", "candle", "match", "flame", "smoke", "ash", "steam",
    ]

    static let chunk9: [String] = [
        "marble", "business", "company", "service", "product", "price", "cost", "value", "budget", "profit", "income", "account", "balance", "payment", "receipt", "copper", "supply", "demand", "silver", "customer",
        "project", "program", "system", "method", "process", "result", "report", "review", "survey", "design", "model", "sample", "detail", "feature", "option", "choice", "chance", "timber", "effort", "progress",
        "meeting", "session", "lesson", "course", "topic", "subject", "chapter", "section", "title", "summary", "article", "essay", "novel", "poem", "speech", "debate", "opinion", "reason", "purpose", "goal",
        "skill", "talent", "habit", "mood", "memory", "dream", "wish", "orchid", "rule", "law", "walnut", "duty", "maple", "peace", "safety", "health", "comfort", "freedom", "cedar", "harmony",
        "willow", "pillar", "orchard", "harvest", "grain", "wheat", "rice", "corn", "bean", "carrot", "potato", "tomato", "onion", "pepper", "berry", "grape", "peach", "melon", "honey", "flour",
    ]

    static let chunk10: [String] = [
        "quickly", "cushion", "carefully", "easily", "gently", "happily", "quietly", "loudly", "neatly", "firmly", "nearly", "hardly", "mostly", "mainly", "simply", "clearly", "truly", "really", "exactly", "suddenly",
        "inside", "outside", "beside", "behind", "beyond", "within", "among", "hammock", "onto", "except", "despite", "instead", "perhaps", "maybe", "already", "anyway", "nobody", "everyone", "anything", "nothing",
        "everything", "somewhere", "anywhere", "everywhere", "whatever", "whenever", "wherever", "neither", "either", "rather", "quite", "indeed", "though", "although", "whether", "unless", "whose", "whom", "itself", "myself",
        "tunnel", "afternoon", "picnic", "concert", "theatre", "museum", "library", "gallery", "festival", "parade", "journey", "voyage", "adventure", "feather", "vacation", "camping", "fishing", "sailing", "cycling", "hiking",
        "puzzle", "riddle", "secret", "treasure", "mystery", "legend", "fable", "rhythm", "melody", "chorus", "guitar", "piano", "violin", "drum", "flute", "trumpet", "whistle", "echo", "silence", "thunder",
    ]
}
