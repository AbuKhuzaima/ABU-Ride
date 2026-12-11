"""
ABU Ride - Authoritative Campus Landmarks & Geospatial Boundary Service
Authoritative landmarks and geographic boundaries for Ahmadu Bello University (Samaru and Kongo Campuses).
All locations are represented in standard GeoJSON [longitude, latitude] format.
Integrates OSM node/way ground truth, Wikidata identifiers, and defensive polygon service areas.
"""
from datetime import datetime, timezone
import math
from typing import Optional, Tuple, Dict, Any, List

# Broad bounding boxes (Retained for defensive sanity checking and fallback)
CAMPUS_BOUNDS = {
    "SAMARU": {
        "min_lat": 11.1300,
        "max_lat": 11.1800,
        "min_lng": 7.6200,
        "max_lng": 7.6800,
    },
    "KONGO": {
        "min_lat": 11.0600,
        "max_lat": 11.1100,
        "min_lng": 7.6900,
        "max_lng": 7.7400,
    }
}

# Authoritative Campus Service Area Polygons (List of (lat, lng) tuples)
# Explicitly encloses academic faculties, halls of residence, staff quarters, and perimeter gates/laybys.
SAMARU_SERVICE_POLYGON: List[Tuple[float, float]] = [
    (11.16250, 7.64200),  # Main Gate layby & Sokoto Road transit entrance
    (11.16450, 7.63300),  # IAR / Agric North-West research perimeter
    (11.16700, 7.64200),  # North campus perimeter / security post
    (11.16450, 7.65300),  # North Gate / Samaru market transit terminal
    (11.15800, 7.66400),  # Queen Amina / East staff quarters
    (11.15000, 7.66700),  # Akenzua Hall / East campus boundary
    (11.14100, 7.66200),  # Danfodio / Phase II perimeter
    (11.14000, 7.65400),  # South Gate (Zaria Road / Aviation link) layby
    (11.14100, 7.64600),  # South-West perimeter / Dam road
    (11.14600, 7.63600),  # West staff quarters
    (11.15500, 7.63500),  # West campus perimeter
    (11.16250, 7.64200),  # Close polygon
]

KONGO_SERVICE_POLYGON: List[Tuple[float, float]] = [
    (11.08900, 7.70600),  # Gaskia Rd / Old Campus North-West
    (11.09300, 7.71600),  # North / New Campus Gate layby
    (11.09200, 7.72200),  # North-East (beyond Aliyu Musdafa / Sardauna)
    (11.08300, 7.72350),  # East (behind Conference Hotel)
    (11.07950, 7.71800),  # South-East perimeter
    (11.08200, 7.70850),  # South / Kongo Main Gate (Zaria Rd) layby
    (11.08400, 7.70650),  # Old Campus Gate transit bay
    (11.08900, 7.70600),  # Close polygon
]

CAMPUS_POLYGONS: Dict[str, List[Tuple[float, float]]] = {
    "SAMARU": SAMARU_SERVICE_POLYGON,
    "KONGO": KONGO_SERVICE_POLYGON,
}

VERIFIED_CAMPUS_LANDMARKS = [
    # =========================================================================
    # SAMARU CAMPUS (MAIN CAMPUS) - 22 Authoritative Landmarks
    # =========================================================================
    {
        "code": "LND_SAMARU_MAIN_GATE",
        "name": "Samaru Main Gate (Sokoto Road)",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.64350, 11.16100]},
        "category": "GATE",
        "aliases": ["Main Gate", "Sokoto Road Gate", "First Gate", "Front Gate"],
        "description": "Primary university gate entrance on Sokoto Road with passenger drop-off layby.",
        "verification_source": "OSM:way/460564520|SATELLITE_VERIFIED",
        "verification_status": "VERIFIED_OSM_SURVEY",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_SAMARU_NORTH_GATE",
        "name": "Samaru North Gate",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.64810, 11.15780]},
        "category": "GATE",
        "aliases": ["North Gate", "Samaru Market Gate", "Commercial Motor Park"],
        "description": "Main northern entrance and commercial vehicle terminal near Samaru market.",
        "verification_source": "OSM:way/671223128|SATELLITE_VERIFIED",
        "verification_status": "VERIFIED_OSM_SURVEY",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_SAMARU_SOUTH_GATE",
        "name": "Samaru South Gate (Zaria Road)",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.65380, 11.14480]},
        "category": "GATE",
        "aliases": ["South Gate", "Aviation Gate", "Danfodio Gate", "Zaria Road Gate"],
        "description": "Southern exit connecting to Zaria Road and Nigerian College of Aviation Technology.",
        "verification_source": "OSM:way/483672017|SATELLITE_VERIFIED",
        "verification_status": "VERIFIED_OSM_SURVEY",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_SAMARU_SENATE",
        "name": "Senate Building Roundabout",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.65240, 11.15230]},
        "category": "ADMIN",
        "aliases": ["Senate", "Senate Building", "Vice Chancellor Office", "Central Admin Roundabout"],
        "description": "Senate complex roundabout, central administrative plaza and bursary.",
        "verification_source": "OSM:node/317739747|OSM:node/4760066321",
        "verification_status": "VERIFIED_OSM_SURVEY",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_SAMARU_KIL",
        "name": "Kashim Ibrahim Library",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.65080, 11.15390]},
        "category": "LIBRARY",
        "aliases": ["KIL", "Main Library", "Central Library", "University Library"],
        "description": "Main university library forecourt, study halls and ICT centre.",
        "verification_source": "Wikidata:Q86340541|OSM:way/483941738",
        "verification_status": "VERIFIED_WIKIDATA_SATELLITE",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_SAMARU_FAC_ENG",
        "name": "Faculty of Engineering Complex",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.64920, 11.15550]},
        "category": "FACULTY",
        "aliases": ["Engineering", "Faculty of Engineering", "Engineering Workshop", "Civil Mech Elect"],
        "description": "Engineering lecture complex, laboratories and department workshops.",
        "verification_source": "OSM:way/168983436|PROVISIONAL_CAMPUS_PLAN_AND_SATELLITE",
        "verification_status": "VERIFIED_OSM_SURVEY",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_SAMARU_FAC_SCI",
        "name": "Faculty of Science Lecture Theatres",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.65310, 11.15420]},
        "category": "FACULTY",
        "aliases": ["Faculty of Science", "Science", "Chemistry Bus Stop", "Biology Physics Theatres"],
        "description": "Faculty of Science central courtyard, lecture theatres and departmental offices.",
        "verification_source": "PROVISIONAL_CAMPUS_PLAN_AND_SATELLITE",
        "verification_status": "PROVISIONAL_NEEDS_FIELD_AUDIT",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_SAMARU_FAC_AGRIC",
        "name": "Faculty of Agriculture Complex",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.64650, 11.15510]},
        "category": "FACULTY",
        "aliases": ["Agriculture", "Faculty of Agric", "Agric Complex", "IAR Complex"],
        "description": "Faculty of Agriculture lecture complex and agricultural research institutes.",
        "verification_source": "PROVISIONAL_CAMPUS_PLAN_AND_SATELLITE",
        "verification_status": "PROVISIONAL_NEEDS_FIELD_AUDIT",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_SAMARU_FAC_ENV",
        "name": "Faculty of Environmental Design",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.65450, 11.15120]},
        "category": "FACULTY",
        "aliases": ["Environmental Design", "FED", "Architecture", "Urban and Regional Planning"],
        "description": "Architecture studios, building technology labs, and environmental design complex.",
        "verification_source": "PROVISIONAL_CAMPUS_PLAN_AND_SATELLITE",
        "verification_status": "PROVISIONAL_NEEDS_FIELD_AUDIT",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_SAMARU_FAC_SOCSCI",
        "name": "Faculty of Social Sciences",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.65200, 11.15010]},
        "category": "FACULTY",
        "aliases": ["Social Sciences", "FSS", "Economics", "Political Science", "Sociology"],
        "description": "Social sciences lecture theatre and department complexes.",
        "verification_source": "PROVISIONAL_CAMPUS_PLAN_AND_SATELLITE",
        "verification_status": "PROVISIONAL_NEEDS_FIELD_AUDIT",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_SAMARU_FAC_ARTS",
        "name": "Faculty of Arts Complex",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.65150, 11.14920]},
        "category": "FACULTY",
        "aliases": ["Arts", "Faculty of Arts", "History English Dept", "Drama Village"],
        "description": "Humanities, languages, archaeology, and department halls.",
        "verification_source": "OSM:way/169402409|PROVISIONAL_CAMPUS_PLAN_AND_SATELLITE",
        "verification_status": "VERIFIED_OSM_SURVEY",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_SAMARU_FAC_EDU",
        "name": "Faculty of Education Complex",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.64750, 11.15310]},
        "category": "FACULTY",
        "aliases": ["Education", "Faculty of Education", "Education Lecture Theatre"],
        "description": "Education lecture halls, micro-teaching laboratories, and offices.",
        "verification_source": "OSM:way/169402377|PROVISIONAL_CAMPUS_PLAN_AND_SATELLITE",
        "verification_status": "VERIFIED_OSM_SURVEY",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_SAMARU_FAC_VET",
        "name": "Faculty of Veterinary Medicine",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.64500, 11.15700]},
        "category": "FACULTY",
        "aliases": ["Vet Med", "Veterinary Medicine", "Vet Hospital"],
        "description": "Veterinary clinical teaching hospital and research laboratories.",
        "verification_source": "Wikidata:Q100947729|PROVISIONAL_CAMPUS_PLAN_AND_SATELLITE",
        "verification_status": "PROVISIONAL_NEEDS_FIELD_AUDIT",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_SAMARU_FAC_PHARM",
        "name": "Faculty of Pharmaceutical Sciences",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.64600, 11.15600]},
        "category": "FACULTY",
        "aliases": ["Pharmacy", "Pharm Sci", "Faculty of Pharmacy"],
        "description": "Pharmaceutical chemistry, pharmacognosy, and clinical pharmacy complex.",
        "verification_source": "PROVISIONAL_CAMPUS_PLAN_AND_SATELLITE",
        "verification_status": "PROVISIONAL_NEEDS_FIELD_AUDIT",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_SAMARU_SULEIMAN",
        "name": "Suleiman Hall Drop-off",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.65430, 11.15050]},
        "category": "HOSTEL",
        "aliases": ["Suleiman Hall", "Suleiman Hostel", "Sulaiman"],
        "description": "Undergraduate student residence perimeter drop-off zone.",
        "verification_source": "OSM:way/488217655|SATELLITE_VERIFIED",
        "verification_status": "VERIFIED_OSM_SURVEY",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_SAMARU_RIBADU",
        "name": "Ribadu Hall Common Drop-off",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.65600, 11.14850]},
        "category": "HOSTEL",
        "aliases": ["Ribadu Hall", "Ribadu Hostel", "Ribadu Common"],
        "description": "Male undergraduate student hostel complex drop-off circle.",
        "verification_source": "OSM:way/250862192|SATELLITE_VERIFIED",
        "verification_status": "VERIFIED_OSM_SURVEY",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_SAMARU_DANFODIO",
        "name": "Danfodio Hall Drop-off",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.65750, 11.14720]},
        "category": "HOSTEL",
        "aliases": ["Danfodio Hall", "Danfodio Hostel", "Fodio Hall"],
        "description": "Male student hall drop-off zone near south campus axis.",
        "verification_source": "PROVISIONAL_CAMPUS_PLAN_AND_SATELLITE",
        "verification_status": "PROVISIONAL_NEEDS_FIELD_AUDIT",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_SAMARU_AMINA",
        "name": "Queen Amina Hall Gate",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.65700, 11.15280]},
        "category": "HOSTEL",
        "aliases": ["Amina Hall", "Queen Amina", "Amina Hostel Gate"],
        "description": "Designated female hall entrance and security drop-off point.",
        "verification_source": "OSM:way/250862195|SATELLITE_VERIFIED",
        "verification_status": "VERIFIED_OSM_SURVEY",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_SAMARU_ALEX",
        "name": "Alexander Hall Gate",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.65620, 11.15180]},
        "category": "HOSTEL",
        "aliases": ["Alex Hall", "Alexander Hostel", "Alex Gate"],
        "description": "Female student residence main entrance and security station.",
        "verification_source": "OSM:way/250862192|SATELLITE_VERIFIED",
        "verification_status": "VERIFIED_OSM_SURVEY",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_SAMARU_SPORTS",
        "name": "University Gymnasium & Sports Complex",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.65100, 11.14650]},
        "category": "SPORTS",
        "aliases": ["Gymnasium", "Sports Complex", "Stadium", "Athletics Pavilion"],
        "description": "University sports complex, football pitch, indoor gym and swimming pool.",
        "verification_source": "OSM:way/250862194|SATELLITE_VERIFIED",
        "verification_status": "VERIFIED_OSM_SURVEY",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_SAMARU_ASSEMBLY",
        "name": "Assembly Hall & Convocation Square",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.65150, 11.15300]},
        "category": "ADMIN",
        "aliases": ["Assembly Hall", "Convocation Square", "Convocation Arena"],
        "description": "Central university event auditorium and ceremonial grounds.",
        "verification_source": "OSM:way/168983432|SATELLITE_VERIFIED",
        "verification_status": "VERIFIED_OSM_SURVEY",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_SAMARU_COMMUNITY_MARKET",
        "name": "ABU Community Market Plaza",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.64550, 11.15950]},
        "category": "COMMERCIAL",
        "aliases": ["Community Market", "Campus Market", "Samaru Campus Mart"],
        "description": "Campus convenience stores, banking ATMs, and student commercial square.",
        "verification_source": "OSM:way/671223128|SATELLITE_VERIFIED",
        "verification_status": "VERIFIED_OSM_SURVEY",
        "is_active": True,
        "is_development_placeholder": False,
    },

    # =========================================================================
    # KONGO CAMPUS (LAW & ADMINISTRATION CAMPUS) - 12 Authoritative Landmarks
    # =========================================================================
    {
        "code": "LND_KONGO_MAIN_GATE",
        "name": "Kongo Main Gate",
        "campus": "KONGO",
        "location": {"type": "Point", "coordinates": [7.71210, 11.08540]},
        "category": "GATE",
        "aliases": ["Kongo Gate", "Main Gate Kongo", "Kaduna Road Gate"],
        "description": "Kongo campus main entrance on Zaria-Kaduna Road with commercial transit bay.",
        "verification_source": "OSM:way/169396513|PROVISIONAL_CAMPUS_PLAN_AND_SATELLITE",
        "verification_status": "PROVISIONAL_NEEDS_FIELD_AUDIT",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_KONGO_OLD_GATE",
        "name": "Kongo Old Campus Gate",
        "campus": "KONGO",
        "location": {"type": "Point", "coordinates": [7.71050, 11.08450]},
        "category": "GATE",
        "aliases": ["Old Campus Gate", "Back Gate Kongo"],
        "description": "Secondary access point for the historic administrative quarter.",
        "verification_source": "PROVISIONAL_CAMPUS_PLAN_AND_SATELLITE",
        "verification_status": "PROVISIONAL_NEEDS_FIELD_AUDIT",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_KONGO_NEW_GATE",
        "name": "Kongo New Campus Gate",
        "campus": "KONGO",
        "location": {"type": "Point", "coordinates": [7.71700, 11.08950]},
        "category": "GATE",
        "aliases": ["New Campus Gate", "Law School Gate Kongo"],
        "description": "Entrance to new academic complexes and postgraduate research wings.",
        "verification_source": "OSM:way/563626379|PROVISIONAL_CAMPUS_PLAN_AND_SATELLITE",
        "verification_status": "PROVISIONAL_NEEDS_FIELD_AUDIT",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_KONGO_FAC_LAW",
        "name": "Faculty of Law Complex",
        "campus": "KONGO",
        "location": {"type": "Point", "coordinates": [7.71450, 11.08620]},
        "category": "FACULTY",
        "aliases": ["Law", "Faculty of Law", "Moot Court", "Law Library"],
        "description": "Moot court, law lecture theatres, law library and Dean's complex.",
        "verification_source": "PROVISIONAL_CAMPUS_PLAN_AND_SATELLITE",
        "verification_status": "PROVISIONAL_NEEDS_FIELD_AUDIT",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_KONGO_FAC_ADMIN",
        "name": "Faculty of Administration Complex",
        "campus": "KONGO",
        "location": {"type": "Point", "coordinates": [7.71300, 11.08750]},
        "category": "FACULTY",
        "aliases": ["Administration", "Faculty of Admin", "Institute of Administration"],
        "description": "Faculty of Administration lecture halls, deanery, and auditorium.",
        "verification_source": "PROVISIONAL_CAMPUS_PLAN_AND_SATELLITE",
        "verification_status": "PROVISIONAL_NEEDS_FIELD_AUDIT",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_KONGO_DEPT_ACCT",
        "name": "Department of Accounting",
        "campus": "KONGO",
        "location": {"type": "Point", "coordinates": [7.71380, 11.08800]},
        "category": "FACULTY",
        "aliases": ["Accounting", "Dept of Accounting", "Accounting Department"],
        "description": "Departmental lecture rooms and academic staff offices.",
        "verification_source": "PROVISIONAL_CAMPUS_PLAN_AND_SATELLITE",
        "verification_status": "PROVISIONAL_NEEDS_FIELD_AUDIT",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_KONGO_DEPT_BUSADMIN",
        "name": "Department of Business Administration",
        "campus": "KONGO",
        "location": {"type": "Point", "coordinates": [7.71420, 11.08700]},
        "category": "FACULTY",
        "aliases": ["Business Admin", "Dept of Business Administration", "Management Studies"],
        "description": "Business and management studies lecture complex.",
        "verification_source": "PROVISIONAL_CAMPUS_PLAN_AND_SATELLITE",
        "verification_status": "PROVISIONAL_NEEDS_FIELD_AUDIT",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_KONGO_DEPT_PUBADMIN",
        "name": "Department of Public Administration & Local Govt",
        "campus": "KONGO",
        "location": {"type": "Point", "coordinates": [7.71250, 11.08680]},
        "category": "FACULTY",
        "aliases": ["Public Admin", "Local Government Studies", "PALG"],
        "description": "Public administration lecture theatre and research units.",
        "verification_source": "PROVISIONAL_CAMPUS_PLAN_AND_SATELLITE",
        "verification_status": "PROVISIONAL_NEEDS_FIELD_AUDIT",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_KONGO_HOTEL",
        "name": "Kongo Conference Hotel",
        "campus": "KONGO",
        "location": {"type": "Point", "coordinates": [7.71600, 11.08410]},
        "category": "HOTEL",
        "aliases": ["Kongo Hotel", "Conference Hotel", "ABU Guest Suites"],
        "description": "University conference hotel, banquet suites, and guest accommodation.",
        "verification_source": "PROVISIONAL_CAMPUS_PLAN_AND_SATELLITE",
        "verification_status": "PROVISIONAL_NEEDS_FIELD_AUDIT",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_KONGO_LIBRARY",
        "name": "Kongo Campus Library",
        "campus": "KONGO",
        "location": {"type": "Point", "coordinates": [7.71350, 11.08720]},
        "category": "LIBRARY",
        "aliases": ["Kongo Library", "Law & Admin Library"],
        "description": "Specialised legal and administrative library collection and e-learning hall.",
        "verification_source": "PROVISIONAL_CAMPUS_PLAN_AND_SATELLITE",
        "verification_status": "PROVISIONAL_NEEDS_FIELD_AUDIT",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_KONGO_SARDAUNA",
        "name": "Sardauna Hall Drop-off",
        "campus": "KONGO",
        "location": {"type": "Point", "coordinates": [7.71500, 11.08850]},
        "category": "HOSTEL",
        "aliases": ["Sardauna Hall", "Sardauna Hostel", "Sardauna"],
        "description": "Student hostel drop-off perimeter and recreational forecourt.",
        "verification_source": "PROVISIONAL_CAMPUS_PLAN_AND_SATELLITE",
        "verification_status": "PROVISIONAL_NEEDS_FIELD_AUDIT",
        "is_active": True,
        "is_development_placeholder": False,
    },
    {
        "code": "LND_KONGO_ALIYU_MUSDAFA",
        "name": "Aliyu Musdafa Hall",
        "campus": "KONGO",
        "location": {"type": "Point", "coordinates": [7.71600, 11.08900]},
        "category": "HOSTEL",
        "aliases": ["Aliyu Musdafa", "Musdafa Hall", "Musdafa Hostel"],
        "description": "Undergraduate student hostel drop-off zone.",
        "verification_source": "PROVISIONAL_CAMPUS_PLAN_AND_SATELLITE",
        "verification_status": "PROVISIONAL_NEEDS_FIELD_AUDIT",
        "is_active": True,
        "is_development_placeholder": False,
    },
]

def seed_authoritative_landmarks(db):
    """
    Idempotently upsert all authoritative campus landmarks into MongoDB by landmark 'code'.
    Preserves existing ObjectIds if documents already exist, updating metadata, aliases,
    names, and coordinates.
    """
    now = datetime.now(timezone.utc).replace(microsecond=0)
    landmarks = db["landmarks"]
    upserted_count = 0

    for item in VERIFIED_CAMPUS_LANDMARKS:
        doc = dict(item)
        code = doc.pop("code")
        doc["updated_at"] = now
        
        result = landmarks.update_one(
            {"code": code},
            {
                "$set": doc,
                "$setOnInsert": {"code": code, "created_at": now}
            },
            upsert=True
        )
        if result.upserted_id or result.modified_count > 0:
            upserted_count += 1

    return len(VERIFIED_CAMPUS_LANDMARKS), upserted_count

def point_in_polygon(lat: float, lng: float, polygon: List[Tuple[float, float]]) -> bool:
    """
    Standard Ray-Casting algorithm for point-in-polygon containment testing.
    Determines if coordinate point (lat, lng) lies strictly inside the given 2D polygon.
    """
    if not polygon or len(polygon) < 3:
        return False

    n = len(polygon)
    inside = False
    p1_lat, p1_lng = polygon[0]

    for i in range(1, n + 1):
        p2_lat, p2_lng = polygon[i % n]
        if min(p1_lat, p2_lat) < lat <= max(p1_lat, p2_lat):
            if lng <= max(p1_lng, p2_lng):
                if p1_lat != p2_lat:
                    x_inters = (lat - p1_lat) * (p2_lng - p1_lng) / (p2_lat - p1_lat) + p1_lng
                if p1_lng == p2_lng or lng <= x_inters:
                    inside = not inside
        p1_lat, p1_lng = p2_lat, p2_lng

    return inside

def is_point_within_campus_polygon(lat: float, lng: float, campus: str) -> bool:
    """
    Check if a (lat, lng) coordinate pair lies within the high-accuracy service polygon
    of the specified campus.
    """
    clean_campus = (campus or "").strip().upper()
    polygon = CAMPUS_POLYGONS.get(clean_campus)
    if not polygon:
        return False
    return point_in_polygon(lat, lng, polygon)

def is_point_within_campus(lat: float, lng: float, campus: str, strict_polygon: bool = False) -> bool:
    """
    Check if a (lat, lng) coordinate pair lies within the operating perimeter of the specified campus.
    When strict_polygon=True, strictly tests the high-accuracy campus service polygon.
    When strict_polygon=False (default for backward compatibility), tests rectangular bounds.
    """
    clean_campus = (campus or "").strip().upper()
    if clean_campus not in CAMPUS_BOUNDS:
        return False
    
    b = CAMPUS_BOUNDS[clean_campus]
    in_box = (b["min_lat"] <= lat <= b["max_lat"]) and (b["min_lng"] <= lng <= b["max_lng"])
    if not in_box:
        return False

    if strict_polygon:
        return is_point_within_campus_polygon(lat, lng, clean_campus)
    return True

def determine_campus_for_coordinates(lat: float, lng: float, require_polygon: bool = False) -> Optional[str]:
    """
    Determine which campus a coordinate pair belongs to, or None if outside all known campuses.
    Evaluates high-accuracy service polygons first, falling back to rectangular bounding boxes.
    """
    # 1. Try high-precision polygon match
    for campus, polygon in CAMPUS_POLYGONS.items():
        if point_in_polygon(lat, lng, polygon):
            return campus

    if require_polygon:
        return None

    # 2. Defensive fallback to rectangular bounding box
    for campus, b in CAMPUS_BOUNDS.items():
        if (b["min_lat"] <= lat <= b["max_lat"]) and (b["min_lng"] <= lng <= b["max_lng"]):
            return campus

    return None

def haversine_meters(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    """Geodesic distance calculation helper in meters."""
    r = 6371000.0
    phi1, phi2 = math.radians(lat1), math.radians(lat2)
    dphi = math.radians(lat2 - lat1)
    dlam = math.radians(lon2 - lon1)
    a = math.sin(dphi / 2.0) ** 2 + math.cos(phi1) * math.cos(phi2) * (math.sin(dlam / 2.0) ** 2)
    return r * 2.0 * math.atan2(math.sqrt(a), math.sqrt(1.0 - a))

def find_nearest_landmark(lat: float, lng: float, campus: Optional[str] = None) -> Tuple[Optional[Dict[str, Any]], float]:
    """
    Find the closest landmark to a given coordinate pair.
    Returns: (nearest_landmark_dict, distance_in_meters)
    """
    target_campus = campus.strip().upper() if campus else None
    closest_landmark = None
    min_dist = float("inf")

    for lm in VERIFIED_CAMPUS_LANDMARKS:
        if target_campus and lm.get("campus") != target_campus:
            continue
        coords = lm.get("location", {}).get("coordinates", [])
        if len(coords) >= 2:
            dist = haversine_meters(lat, lng, coords[1], coords[0])
            if dist < min_dist:
                min_dist = dist
                closest_landmark = lm

    return closest_landmark, min_dist
