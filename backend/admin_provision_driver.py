"""
ABU Ride — Administrative Driver Provisioning Utility
Milestone 4.8 / Driver Experience Operational Support

Allows administrators and developers to securely provision approved driver test accounts
in the local development or persistent MongoDB database without exposing passwords,
hashes, or tokens in logs or console output.

Usage (Interactive secure password prompt):
    python backend/admin_provision_driver.py --email custom.driver@abu.edu.ng

Usage (Environment variable password):
    $env:DRIVER_PASSWORD="<your-secure-password>"
    python backend/admin_provision_driver.py --email custom.driver@abu.edu.ng
"""
import os
import sys
import argparse
import getpass
from datetime import datetime, timezone

# Ensure backend directory is in python path
backend_dir = os.path.dirname(os.path.abspath(__file__))
if backend_dir not in sys.path:
    sys.path.insert(0, backend_dir)

from app import create_app
from app.db import get_db
from app.auth import hash_password
from app.services.driver_eligibility import provision_driver_profile

def provision_driver(
    email: str,
    full_name: str,
    phone: str,
    password: str,
    vehicle_category: str = "TRICYCLE",
    plate_number: str = "ABU-KNG-101",
    authorized_campuses: list[str] = None,
    make: str = "Bajaj",
    model: str = "RE Compact",
    color: str = "Yellow/Green",
    db_name: str = None,
):
    if not email or "@" not in email:
        raise ValueError("A valid email address is required.")
    if not password or len(password) < 8:
        raise ValueError("Password must be at least 8 characters long.")

    campuses = authorized_campuses or ["SAMARU", "KONGO"]

    app = create_app(os.getenv("FLASK_ENV", "development"))
    with app.app_context():
        db = get_db(app)

        # Hash password securely using standard bcrypt
        hashed = hash_password(password)
        now = datetime.now(timezone.utc).replace(microsecond=0)

        # 1. Upsert user account in 'users' collection
        user_doc = {
            "full_name": full_name,
            "email": email.strip().lower(),
            "phone": phone.strip(),
            "password_hash": hashed,
            "role": "DRIVER",
            "matric_number": None,
            "staff_number": None,
            "is_active": True,
            "updated_at": now,
        }

        existing = db["users"].find_one({"email": email.strip().lower()})
        if existing:
            user_id = str(existing["_id"])
            db["users"].update_one(
                {"_id": existing["_id"]},
                {"$set": user_doc}
            )
            created_or_updated = "Updated existing"
        else:
            user_doc["created_at"] = now
            res = db["users"].insert_one(user_doc)
            user_id = str(res.inserted_id)
            created_or_updated = "Created new"

        # 2. Administratively provision approved driver profile in 'driver_profiles'
        vehicle_details = {
            "plate_number": plate_number,
            "make": make,
            "model": model,
            "color": color,
        }

        profile = provision_driver_profile(
            db=db,
            driver_id=user_id,
            vehicle_category=vehicle_category,
            vehicle_details=vehicle_details,
            authorized_campuses=campuses,
            is_approved=True,
            approval_status="APPROVED",
            approved_by="system_admin",
            is_active=True,
            is_suspended=False,
            is_available=True,
        )

        return {
            "action": created_or_updated,
            "user_id": user_id,
            "email": email.strip().lower(),
            "full_name": full_name,
            "phone": phone,
            "role": "DRIVER",
            "is_active": True,
            "approval_status": profile["approval_status"],
            "is_approved": profile["is_approved"],
            "is_suspended": profile["is_suspended"],
            "vehicle_category": profile["vehicle_category"],
            "authorized_campuses": profile["authorized_campuses"],
        }

def main():
    parser = argparse.ArgumentParser(
        description="ABU Ride — Administrative Driver Provisioning Utility"
    )
    parser.add_argument(
        "--email",
        default="garba.driver@abu.edu.ng",
        help="Driver email identifier (default: garba.driver@abu.edu.ng)",
    )
    parser.add_argument(
        "--name",
        default="Garba Usman (Driver)",
        help="Driver full name",
    )
    parser.add_argument(
        "--phone",
        default="+2348020000002",
        help="Driver phone number",
    )
    parser.add_argument(
        "--category",
        default="TRICYCLE",
        choices=["TRICYCLE", "CAR"],
        help="Vehicle category (TRICYCLE or CAR)",
    )
    parser.add_argument(
        "--plate",
        default="ABU-KNG-101",
        help="Vehicle plate number",
    )
    parser.add_argument(
        "--campuses",
        default="SAMARU,KONGO",
        help="Comma-separated authorized campuses",
    )

    args = parser.parse_args()

    # Retrieve password securely: environment variable or masked interactive prompt
    password = os.getenv("DRIVER_PASSWORD")
    if not password:
        password = getpass.getpass("Enter driver password (min 8 chars, input hidden): ")
        if not password or len(password) < 8:
            print("[ERROR] Password must be at least 8 characters long.", file=sys.stderr)
            sys.exit(1)
        confirm = getpass.getpass("Confirm driver password: ")
        if password != confirm:
            print("[ERROR] Passwords do not match.", file=sys.stderr)
            sys.exit(1)

    campuses_list = [c.strip().upper() for c in args.campuses.split(",") if c.strip()]

    try:
        result = provision_driver(
            email=args.email,
            full_name=args.name,
            phone=args.phone,
            password=password,
            vehicle_category=args.category,
            plate_number=args.plate,
            authorized_campuses=campuses_list,
        )

        print("\n" + "=" * 65)
        print(">>> ABU RIDE DRIVER ACCOUNT PROVISIONED SUCCESSFULLY")
        print(f"  Action:              {result['action']}")
        print(f"  Identifier (Email):  {result['email']}")
        print(f"  Full Name:           {result['full_name']}")
        print(f"  Phone:               {result['phone']}")
        print(f"  Role:                {result['role']}")
        print(f"  User Active:         {result['is_active']}")
        print(f"  Approval Status:     {result['approval_status']}")
        print(f"  Is Approved:         {result['is_approved']}")
        print(f"  Is Suspended:        {result['is_suspended']}")
        print(f"  Vehicle Category:    {result['vehicle_category']}")
        print(f"  Authorized Campuses: {', '.join(result['authorized_campuses'])}")
        print("  Password:            [CONFIDENTIAL - SECURELY STORED VIA BCRYPT]")
        print("=" * 65 + "\n")
    except Exception as ex:
        print(f"[ERROR] Provisioning failed: {ex}", file=sys.stderr)
        sys.exit(1)

if __name__ == "__main__":
    main()

