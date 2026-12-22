#!/usr/bin/env python3
"""Idempotently create and configure the 4 WuMind consumable IAP SKUs in App Store Connect."""

import hashlib
import json
import os
import struct
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import zlib

import jwt

BUNDLE_ID = "com.kriswu.shiftreminder"
API_BASE = "https://api.appstoreconnect.apple.com"


def make_review_png(width: int = 1024, height: int = 1024) -> bytes:
    """Build a valid solid dark-slate PNG in memory using only Python stdlib."""
    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    row = b"\x00" + (b"\x14\x18\x24" * width)
    idat = zlib.compress(row * height, level=6)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", idat) + chunk(b"IEND", b"")

SKUS = [
    {
        "productId": "com.kriswu.wumind.credit.6",
        "refName": "WuMind Credit 6",
        "zhName": "轻量流量包",
        "zhDesc": "WuMind 内置通道 ¥6 充值额度，支持全部对话、生图与视频模型按量计费。",
        "targetPrice": 6.0,
    },
    {
        "productId": "com.kriswu.wumind.credit.18",
        "refName": "WuMind Credit 18",
        "zhName": "常用流量包",
        "zhDesc": "WuMind 内置通道 ¥18 充值额度，支持全部对话、生图与视频模型按量计费。",
        "targetPrice": 18.0,
    },
    {
        "productId": "com.kriswu.wumind.credit.68",
        "refName": "WuMind Credit 68",
        "zhName": "深度研发包",
        "zhDesc": "WuMind 内置通道 ¥68 充值额度，支持全部对话、生图与视频模型按量计费。",
        "targetPrice": 68.0,
    },
    {
        "productId": "com.kriswu.wumind.credit.198",
        "refName": "WuMind Credit 198",
        "zhName": "重度旗舰包",
        "zhDesc": "WuMind 内置通道 ¥198 充值额度，支持全部对话、生图与视频模型按量计费。",
        "targetPrice": 198.0,
    },
]


def make_token(key_id: str, issuer_id: str, key_pem: str) -> str:
    now = int(time.time())
    return jwt.encode(
        {"iss": issuer_id, "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"},
        key_pem,
        algorithm="ES256",
        headers={"kid": key_id},
    )


def asc_request(method: str, path_or_url: str, token: str, body=None):
    url = path_or_url if path_or_url.startswith("http") else f"{API_BASE}{path_or_url}"
    data = json.dumps(body).encode("utf-8") if body is not None else None
    req = urllib.request.Request(
        url,
        data=data,
        method=method,
        headers={
            "Authorization": f"Bearer {token}",
            "Content-Type": "application/json",
            "Accept": "application/json",
        },
    )
    with urllib.request.urlopen(req, timeout=30) as resp:
        raw = resp.read()
        return json.loads(raw) if raw else {}


def format_http_error(err: urllib.error.HTTPError) -> str:
    try:
        detail = err.read().decode("utf-8", errors="replace")
    except Exception:
        detail = str(err)
    return f"HTTP {err.code}: {detail}"


def find_chn_price_point(iap_id: str, target_price: float, token: str):
    url = f"/v2/inAppPurchases/{iap_id}/pricePoints?filter[territory]=CHN&limit=200"
    best = None
    best_diff = float("inf")
    pages = 0
    while url and pages < 8:
        pages += 1
        res = asc_request("GET", url, token)
        for item in res.get("data", []):
            attrs = item.get("attributes", {})
            raw_price = attrs.get("customerPrice")
            if raw_price is None:
                continue
            try:
                price_val = float(raw_price)
            except (TypeError, ValueError):
                continue
            diff = abs(price_val - target_price)
            if diff <= 0.01:
                return item["id"], price_val, True
            if diff < best_diff:
                best_diff = diff
                best = (item["id"], price_val, False)
        url = (res.get("links") or {}).get("next")
    if best:
        return best
    return None, None, False


def main() -> int:
    key_id = os.environ["ASC_KEY_ID"].strip()
    issuer_id = os.environ["ASC_ISSUER_ID"].strip()
    key_path = os.environ["ASC_KEY_PATH"].strip()
    with open(key_path, "r", encoding="utf-8") as f:
        key_pem = f.read()

    token = make_token(key_id, issuer_id, key_pem)

    apps = asc_request("GET", f"/v1/apps?filter[bundleId]={urllib.parse.quote(BUNDLE_ID)}", token).get("data", [])
    if not apps:
        print(json.dumps({"error": f"App not found for bundleId={BUNDLE_ID}"}, ensure_ascii=False))
        return 1
    app_id = apps[0]["id"]
    print(f"Found app {BUNDLE_ID} -> app_id={app_id}")

    existing_iaps = {}
    url = f"/v1/apps/{app_id}/inAppPurchasesV2?limit=200"
    while url:
        res = asc_request("GET", url, token)
        for item in res.get("data", []):
            pid = (item.get("attributes") or {}).get("productId")
            if pid:
                existing_iaps[pid] = item
        url = (res.get("links") or {}).get("next")
    print(f"Existing IAP count: {len(existing_iaps)} ({sorted(existing_iaps.keys())})")

    all_territories = None
    summary = []
    had_fatal = False

    for spec in SKUS:
        product_id = spec["productId"]
        entry = {
            "productId": product_id,
            "id": None,
            "state": None,
            "created": False,
            "localization": None,
            "price": None,
            "availability": None,
            "notes": [],
        }

        try:
            if product_id in existing_iaps:
                iap_id = existing_iaps[product_id]["id"]
                entry["id"] = iap_id
                entry["notes"].append("already_exists")
            else:
                payload = {
                    "data": {
                        "type": "inAppPurchases",
                        "attributes": {
                            "name": spec["refName"],
                            "productId": product_id,
                            "inAppPurchaseType": "CONSUMABLE",
                            "reviewNote": "WuMind AI 内置余额充值包，按实际消耗实时扣费，余额永不过期。",
                        },
                        "relationships": {
                            "app": {"data": {"type": "apps", "id": app_id}},
                        },
                    }
                }
                created = asc_request("POST", "/v2/inAppPurchases", token, payload)
                iap_id = created["data"]["id"]
                entry["id"] = iap_id
                entry["created"] = True
                entry["notes"].append("created")
        except urllib.error.HTTPError as err:
            had_fatal = True
            entry["notes"].append(f"create_failed: {format_http_error(err)}")
            summary.append(entry)
            continue

        # 1. Localization (zh-Hans)
        try:
            locs = asc_request("GET", f"/v2/inAppPurchases/{iap_id}/inAppPurchaseLocalizations?limit=50", token).get("data", [])
            has_zh = any((loc.get("attributes") or {}).get("locale") == "zh-Hans" for loc in locs)
            if has_zh:
                entry["localization"] = "exists:zh-Hans"
            else:
                loc_payload = {
                    "data": {
                        "type": "inAppPurchaseLocalizations",
                        "attributes": {
                            "locale": "zh-Hans",
                            "name": spec["zhName"],
                            "description": spec["zhDesc"],
                        },
                        "relationships": {
                            "inAppPurchaseV2": {
                                "data": {"type": "inAppPurchases", "id": iap_id}
                            }
                        },
                    }
                }
                asc_request("POST", "/v1/inAppPurchaseLocalizations", token, loc_payload)
                entry["localization"] = "created:zh-Hans"
        except urllib.error.HTTPError as err:
            entry["localization"] = "error"
            entry["notes"].append(f"localization_failed: {format_http_error(err)}")

        # 2. CHN Price Schedule
        try:
            has_price = False
            try:
                sched = asc_request("GET", f"/v2/inAppPurchases/{iap_id}/iapPriceSchedule", token)
                if sched.get("data"):
                    has_price = True
            except urllib.error.HTTPError as err:
                if err.code != 404:
                    raise

            if has_price:
                entry["price"] = "exists"
            else:
                pp_id, pp_val, exact = find_chn_price_point(iap_id, spec["targetPrice"], token)
                if not pp_id:
                    entry["price"] = "no_price_point"
                    entry["notes"].append("price_point_not_found_for_CHN")
                else:
                    price_payload = {
                        "data": {
                            "type": "inAppPurchasePriceSchedules",
                            "relationships": {
                                "inAppPurchase": {
                                    "data": {"type": "inAppPurchases", "id": iap_id}
                                },
                                "baseTerritory": {
                                    "data": {"type": "territories", "id": "CHN"}
                                },
                                "manualPrices": {
                                    "data": [{"type": "inAppPurchasePrices", "id": "${price1}"}]
                                },
                            },
                        },
                        "included": [
                            {
                                "type": "inAppPurchasePrices",
                                "id": "${price1}",
                                "attributes": {"startDate": None},
                                "relationships": {
                                    "inAppPurchaseV2": {
                                        "data": {"type": "inAppPurchases", "id": iap_id}
                                    },
                                    "inAppPurchasePricePoint": {
                                        "data": {"type": "inAppPurchasePricePoints", "id": pp_id}
                                    },
                                },
                            }
                        ],
                    }
                    asc_request("POST", "/v1/inAppPurchasePriceSchedules", token, price_payload)
                    tag = "exact" if exact else "nearest"
                    entry["price"] = f"created:CHN={pp_val}({tag})"
        except urllib.error.HTTPError as err:
            entry["price"] = "error"
            entry["notes"].append(f"price_failed: {format_http_error(err)}")

        # 3. Availability (all territories)
        try:
            has_avail = False
            try:
                avail = asc_request("GET", f"/v2/inAppPurchases/{iap_id}/inAppPurchaseAvailability", token)
                if avail.get("data"):
                    has_avail = True
            except urllib.error.HTTPError as err:
                if err.code != 404:
                    raise

            if has_avail:
                entry["availability"] = "exists"
            else:
                if all_territories is None:
                    t_res = asc_request("GET", "/v1/territories?limit=200", token)
                    all_territories = [t["id"] for t in t_res.get("data", [])]
                avail_payload = {
                    "data": {
                        "type": "inAppPurchaseAvailabilities",
                        "attributes": {"availableInNewTerritories": True},
                        "relationships": {
                            "inAppPurchase": {
                                "data": {"type": "inAppPurchases", "id": iap_id}
                            },
                            "availableTerritories": {
                                "data": [{"type": "territories", "id": tid} for tid in all_territories]
                            },
                        },
                    }
                }
                asc_request("POST", "/v1/inAppPurchaseAvailabilities", token, avail_payload)
                entry["availability"] = f"created:{len(all_territories)}_territories"
        except urllib.error.HTTPError as err:
            entry["availability"] = "error"
            entry["notes"].append(f"availability_failed: {format_http_error(err)}")

        # 3b. App Store Review Screenshot (required to exit MISSING_METADATA)
        try:
            has_shot = False
            try:
                shot = asc_request("GET", f"/v2/inAppPurchases/{iap_id}/appStoreReviewScreenshot", token)
                if shot.get("data"):
                    has_shot = True
            except urllib.error.HTTPError as err:
                if err.code != 404:
                    raise

            if has_shot:
                entry["reviewScreenshot"] = "exists"
            else:
                png_bytes = make_review_png(1024, 1024)
                md5_hex = hashlib.md5(png_bytes).hexdigest()
                reserve_payload = {
                    "data": {
                        "type": "inAppPurchaseAppStoreReviewScreenshots",
                        "attributes": {
                            "fileName": f"{product_id}.png",
                            "fileSize": len(png_bytes),
                        },
                        "relationships": {
                            "inAppPurchaseV2": {
                                "data": {"type": "inAppPurchases", "id": iap_id}
                            }
                        },
                    }
                }
                reserved = asc_request("POST", "/v1/inAppPurchaseAppStoreReviewScreenshots", token, reserve_payload)
                shot_id = reserved["data"]["id"]
                ops = (reserved["data"].get("attributes") or {}).get("uploadOperations") or []
                for op in ops:
                    op_url = op["url"]
                    op_method = op.get("method", "PUT")
                    offset = int(op.get("offset", 0))
                    length = int(op.get("length", len(png_bytes)))
                    headers = {h["name"]: h["value"] for h in (op.get("requestHeaders") or [])}
                    put_req = urllib.request.Request(op_url, data=png_bytes[offset:offset + length], method=op_method, headers=headers)
                    with urllib.request.urlopen(put_req, timeout=30) as _:
                        pass
                commit_payload = {
                    "data": {
                        "type": "inAppPurchaseAppStoreReviewScreenshots",
                        "id": shot_id,
                        "attributes": {
                            "uploaded": True,
                            "sourceFileChecksum": md5_hex,
                        },
                    }
                }
                asc_request("PATCH", f"/v1/inAppPurchaseAppStoreReviewScreenshots/{shot_id}", token, commit_payload)
                entry["reviewScreenshot"] = "uploaded"
        except urllib.error.HTTPError as err:
            entry["reviewScreenshot"] = "error"
            entry["notes"].append(f"screenshot_failed: {format_http_error(err)}")

        # 4. Read back final state
        try:
            final = asc_request("GET", f"/v2/inAppPurchases/{iap_id}", token)
            entry["state"] = (final.get("data") or {}).get("attributes", {}).get("state")
        except urllib.error.HTTPError as err:
            entry["notes"].append(f"readback_failed: {format_http_error(err)}")

        summary.append(entry)

    print("=== ASC_IAP_SYNC_SUMMARY ===")
    print(json.dumps(summary, ensure_ascii=False, indent=2))
    return 1 if had_fatal else 0


if __name__ == "__main__":
    sys.exit(main())
