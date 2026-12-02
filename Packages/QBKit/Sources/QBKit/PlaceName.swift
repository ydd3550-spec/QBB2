import Foundation

/// Place of birth in Arabic where the parts are known ("New York City, New York, USA" →
/// "نيويورك، نيويورك، الولايات المتحدة"). A part with no Arabic name stays as written.
public enum PlaceName {
    public static func arabic(_ place: String) -> String {
        let parts = place.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !parts.isEmpty else { return place }
        let out = parts.map { p -> String in
            let k = p.lowercased().replacingOccurrences(of: ".", with: "")
            return names[k] ?? p
        }
        // Neighbouring parts that came out the same ("New York City, New York") are kept: city and state.
        return out.joined(separator: "، ")
    }

    /// True when every part has an Arabic name.
    public static func fullyArabic(_ place: String) -> Bool {
        place.split(separator: ",").allSatisfy { names[$0.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: ".", with: "")] != nil }
    }

    static let names: [String: String] = [
        // countries
        "usa": "الولايات المتحدة", "us": "الولايات المتحدة", "united states": "الولايات المتحدة",
        "united states of america": "الولايات المتحدة", "uk": "المملكة المتحدة", "united kingdom": "المملكة المتحدة",
        "england": "إنجلترا", "scotland": "اسكتلندا", "wales": "ويلز", "northern ireland": "أيرلندا الشمالية",
        "ireland": "أيرلندا", "canada": "كندا", "australia": "أستراليا", "new zealand": "نيوزيلندا",
        "france": "فرنسا", "germany": "ألمانيا", "west germany": "ألمانيا الغربية", "east germany": "ألمانيا الشرقية",
        "italy": "إيطاليا", "spain": "إسبانيا", "portugal": "البرتغال", "netherlands": "هولندا", "belgium": "بلجيكا",
        "switzerland": "سويسرا", "austria": "النمسا", "sweden": "السويد", "norway": "النرويج", "denmark": "الدنمارك",
        "finland": "فنلندا", "iceland": "آيسلندا", "poland": "بولندا", "russia": "روسيا", "ussr": "الاتحاد السوفيتي",
        "ukraine": "أوكرانيا", "greece": "اليونان", "turkey": "تركيا", "türkiye": "تركيا", "israel": "إسرائيل",
        "mexico": "المكسيك", "brazil": "البرازيل", "argentina": "الأرجنتين", "chile": "تشيلي", "colombia": "كولومبيا",
        "peru": "بيرو", "cuba": "كوبا", "puerto rico": "بورتوريكو", "japan": "اليابان", "china": "الصين",
        "hong kong": "هونغ كونغ", "taiwan": "تايوان", "south korea": "كوريا الجنوبية", "korea": "كوريا",
        "india": "الهند", "pakistan": "باكستان", "iran": "إيران", "afghanistan": "أفغانستان", "indonesia": "إندونيسيا",
        "philippines": "الفلبين", "thailand": "تايلاند", "vietnam": "فيتنام", "malaysia": "ماليزيا", "singapore": "سنغافورة",
        "south africa": "جنوب أفريقيا", "nigeria": "نيجيريا", "kenya": "كينيا", "ethiopia": "إثيوبيا",
        "egypt": "مصر", "saudi arabia": "السعودية", "kingdom of saudi arabia": "السعودية", "kuwait": "الكويت",
        "united arab emirates": "الإمارات", "uae": "الإمارات", "qatar": "قطر", "bahrain": "البحرين", "oman": "عُمان",
        "yemen": "اليمن", "iraq": "العراق", "syria": "سوريا", "lebanon": "لبنان", "jordan": "الأردن",
        "palestine": "فلسطين", "sudan": "السودان", "libya": "ليبيا", "tunisia": "تونس", "algeria": "الجزائر",
        "morocco": "المغرب", "czech republic": "التشيك", "czechia": "التشيك", "hungary": "المجر", "romania": "رومانيا",
        "serbia": "صربيا", "croatia": "كرواتيا", "bulgaria": "بلغاريا",
        // US states
        "alabama": "ألاباما", "alaska": "ألاسكا", "arizona": "أريزونا", "arkansas": "أركنساس", "california": "كاليفورنيا",
        "colorado": "كولورادو", "connecticut": "كونيتيكت", "delaware": "ديلاوير", "florida": "فلوريدا", "georgia": "جورجيا",
        "hawaii": "هاواي", "idaho": "أيداهو", "illinois": "إلينوي", "indiana": "إنديانا", "iowa": "آيوا", "kansas": "كانساس",
        "kentucky": "كنتاكي", "louisiana": "لويزيانا", "maine": "مين", "maryland": "ماريلاند", "massachusetts": "ماساتشوستس",
        "michigan": "ميشيغان", "minnesota": "مينيسوتا", "mississippi": "ميسيسيبي", "missouri": "ميزوري", "montana": "مونتانا",
        "nebraska": "نبراسكا", "nevada": "نيفادا", "new hampshire": "نيوهامبشير", "new jersey": "نيوجيرسي",
        "new mexico": "نيومكسيكو", "new york": "نيويورك", "north carolina": "كارولاينا الشمالية",
        "north dakota": "داكوتا الشمالية", "ohio": "أوهايو", "oklahoma": "أوكلاهوما", "oregon": "أوريغون",
        "pennsylvania": "بنسلفانيا", "rhode island": "رود آيلاند", "south carolina": "كارولاينا الجنوبية",
        "south dakota": "داكوتا الجنوبية", "tennessee": "تينيسي", "texas": "تكساس", "utah": "يوتا", "vermont": "فيرمونت",
        "virginia": "فيرجينيا", "washington": "واشنطن", "west virginia": "فيرجينيا الغربية", "wisconsin": "ويسكونسن",
        "wyoming": "وايومنغ", "washington dc": "واشنطن العاصمة", "district of columbia": "واشنطن العاصمة",
        "ca": "كاليفورنيا", "ny": "نيويورك", "tx": "تكساس", "fl": "فلوريدا", "il": "إلينوي", "nj": "نيوجيرسي",
        "pa": "بنسلفانيا", "ma": "ماساتشوستس", "oh": "أوهايو", "mi": "ميشيغان", "ga": "جورجيا", "wa": "واشنطن",
        // Canadian provinces, UK and Australian regions
        "ontario": "أونتاريو", "quebec": "كيبك", "québec": "كيبك", "british columbia": "كولومبيا البريطانية",
        "alberta": "ألبرتا", "manitoba": "مانيتوبا", "nova scotia": "نوفا سكوشا", "new south wales": "نيو ساوث ويلز",
        "victoria": "فيكتوريا", "queensland": "كوينزلاند", "western australia": "أستراليا الغربية",
        "greater london": "لندن الكبرى",
        // cities
        "new york city": "نيويورك", "manhattan": "مانهاتن", "brooklyn": "بروكلين", "queens": "كوينز", "bronx": "برونكس",
        "the bronx": "برونكس", "staten island": "ستاتن آيلاند", "los angeles": "لوس أنجلوس", "hollywood": "هوليوود",
        "san francisco": "سان فرانسيسكو", "san diego": "سان دييغو", "chicago": "شيكاغو", "boston": "بوسطن",
        "philadelphia": "فيلادلفيا", "houston": "هيوستن", "dallas": "دالاس", "austin": "أوستن", "miami": "ميامي",
        "atlanta": "أتلانتا", "seattle": "سياتل", "detroit": "ديترويت", "denver": "دنفر", "las vegas": "لاس فيغاس",
        "new orleans": "نيو أورلينز", "honolulu": "هونولولو", "baltimore": "بالتيمور", "cleveland": "كليفلاند",
        "pittsburgh": "بيتسبرغ", "phoenix": "فينيكس", "portland": "بورتلاند", "minneapolis": "مينيابوليس",
        "nashville": "ناشفيل", "memphis": "ممفيس", "oakland": "أوكلاند", "long beach": "لونغ بيتش",
        "santa monica": "سانتا مونيكا", "pasadena": "باسادينا", "beverly hills": "بيفرلي هيلز",
        "toronto": "تورنتو", "vancouver": "فانكوفر", "montreal": "مونتريال", "montréal": "مونتريال", "ottawa": "أوتاوا",
        "london": "لندن", "manchester": "مانشستر", "liverpool": "ليفربول", "birmingham": "برمنغهام", "leeds": "ليدز",
        "bristol": "بريستول", "edinburgh": "إدنبرة", "glasgow": "غلاسكو", "cardiff": "كارديف", "belfast": "بلفاست",
        "dublin": "دبلن", "paris": "باريس", "lyon": "ليون", "marseille": "مرسيليا", "nice": "نيس", "berlin": "برلين",
        "munich": "ميونخ", "hamburg": "هامبورغ", "cologne": "كولونيا", "frankfurt": "فرانكفورت", "rome": "روما",
        "milan": "ميلانو", "naples": "نابولي", "florence": "فلورنسا", "turin": "تورينو", "madrid": "مدريد",
        "barcelona": "برشلونة", "seville": "إشبيلية", "lisbon": "لشبونة", "amsterdam": "أمستردام", "brussels": "بروكسل",
        "vienna": "فيينا", "zurich": "زيورخ", "geneva": "جنيف", "stockholm": "ستوكهولم", "oslo": "أوسلو",
        "copenhagen": "كوبنهاغن", "helsinki": "هلسنكي", "warsaw": "وارسو", "prague": "براغ", "budapest": "بودابست",
        "athens": "أثينا", "moscow": "موسكو", "saint petersburg": "سانت بطرسبرغ", "st petersburg": "سانت بطرسبرغ",
        "kyiv": "كييف", "kiev": "كييف", "istanbul": "إسطنبول", "ankara": "أنقرة", "izmir": "إزمير",
        "sydney": "سيدني", "melbourne": "ملبورن", "brisbane": "بريزبن", "perth": "بيرث", "adelaide": "أديلايد",
        "auckland": "أوكلاند", "wellington": "ويلينغتون", "tokyo": "طوكيو", "osaka": "أوساكا", "kyoto": "كيوتو",
        "seoul": "سول", "busan": "بوسان", "beijing": "بكين", "shanghai": "شنغهاي", "taipei": "تايبيه",
        "mumbai": "مومباي", "bombay": "بومباي", "new delhi": "نيودلهي", "delhi": "دلهي", "kolkata": "كولكاتا",
        "chennai": "تشيناي", "bangalore": "بنغالور", "hyderabad": "حيدر آباد", "karachi": "كراتشي", "lahore": "لاهور",
        "tehran": "طهران", "mexico city": "مكسيكو سيتي", "rio de janeiro": "ريو دي جانيرو", "são paulo": "ساو باولو",
        "sao paulo": "ساو باولو", "buenos aires": "بوينس آيرس", "havana": "هافانا", "johannesburg": "جوهانسبرغ",
        "cape town": "كيب تاون", "lagos": "لاغوس", "nairobi": "نيروبي",
        "cairo": "القاهرة", "alexandria": "الإسكندرية", "giza": "الجيزة", "riyadh": "الرياض", "jeddah": "جدة",
        "mecca": "مكة", "makkah": "مكة", "medina": "المدينة المنورة", "dammam": "الدمام", "kuwait city": "مدينة الكويت",
        "dubai": "دبي", "abu dhabi": "أبوظبي", "sharjah": "الشارقة", "doha": "الدوحة", "manama": "المنامة",
        "muscat": "مسقط", "baghdad": "بغداد", "basra": "البصرة", "damascus": "دمشق", "aleppo": "حلب", "beirut": "بيروت",
        "amman": "عمّان", "jerusalem": "القدس", "gaza": "غزة", "khartoum": "الخرطوم", "tripoli": "طرابلس",
        "tunis": "تونس", "algiers": "الجزائر", "casablanca": "الدار البيضاء", "rabat": "الرباط", "marrakesh": "مراكش",
        "sanaa": "صنعاء", "aden": "عدن"
    ]
}
