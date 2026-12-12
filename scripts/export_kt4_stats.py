#!/usr/bin/env python
"""Выгрузка Таблицы Б.1 (отчёт КТ № 3) из PostgreSQL: Markdown + CSV.

    python scripts/export_kt4_stats.py --cutoff 2026-12-24 --exclude-internal

Подключение берётся из DATABASE_URL (asyncpg-префикс допускается).
Определения (фиксируются в выводе):
  Nпер      - уникальные browser_session_id с событием page_visit;
  Nезд      - пользователи с summary_viewed (итог завершённой поездки открыт);
  Nезд,закр - из Nезд те, у кого с первого summary_viewed прошло 7 суток к --cutoff;
  открытые  - Nезд минус Nезд,закр (окно ещё не закрыто);
  Nакт      - из Nезд,закр те, у кого >= 3 корректных поездок за 7 суток от первой;
  x из n    - заявки на «Про» из Nакт (n = Nакт), с разбивкой по тарифам;
  платящие  - не фиксируется платёжной системой, всегда 0 (оплаты нет).
Корректная поездка: duration > 30 с и distance >= 1.0 км.
"""
import argparse
import asyncio
import csv
import io
import os
import sys
from datetime import datetime, timedelta, timezone

from sqlalchemy import text
from sqlalchemy.ext.asyncio import create_async_engine

WINDOW = timedelta(days=7)
CHANNELS = [("circle1", "1-й круг (circle1)"), ("circle2", "2-й круг (circle2)"), ("cold", "Холодный канал (cold)")]
DIAG = ("none", "Без метки / спорные пересылки")


def pct(num, den, na=None):
    """'числитель / знаменатель (XX,X %)'; 'н/р' при нулевом знаменателе, 'н/п' если неприменимо."""
    if not den:
        return "н/р"  # нулевой знаменатель важнее неприменимости: считать нечего
    if na:
        return na
    return f"{num} / {den} ({num / den * 100:.1f} %)".replace(".", ",")


def _aware(value):
    return value if value.tzinfo else value.replace(tzinfo=timezone.utc)


async def collect(url, cutoff, exclude_internal):
    engine = create_async_engine(url)
    internal = "AND COALESCE(u.is_internal_test, FALSE) = FALSE" if exclude_internal else ""
    end = cutoff + timedelta(days=1)  # --cutoff включительно
    try:
        async with engine.connect() as c:
            # Nпер: браузеры; канал берём из события (initial_ref известен ещё до регистрации).
            visits = (await c.execute(text("""
                SELECT e.browser_session_id AS bsid, MIN(e.channel_type) AS ch
                FROM experiment_events e LEFT JOIN users u ON u.id = e.user_id
                WHERE e.event_type = 'page_visit' AND e.browser_session_id IS NOT NULL AND e.created_at < :end
                """ + internal + """
                GROUP BY e.browser_session_id"""), {"end": end})).all()
            # Пользователи с итогом поездки.
            rider_rows = (await c.execute(text("""
                SELECT u.id, COALESCE(u.channel_type, 'none') AS ch, MIN(e.created_at) AS first_summary
                FROM experiment_events e JOIN users u ON u.id = e.user_id
                WHERE e.event_type = 'summary_viewed' AND e.created_at < :end """ + internal + """
                GROUP BY u.id, u.channel_type"""), {"end": end})).all()
            trips = (await c.execute(text("""
                SELECT t.user_id, t.created_at FROM trips t JOIN users u ON u.id = t.user_id
                WHERE t.duration_seconds > 30 AND t.distance_km >= 1.0 AND t.created_at < :end """ + internal + """
                ORDER BY t.user_id, t.created_at"""), {"end": end})).all()
            orders = (await c.execute(text("""
                SELECT p.user_id, p.tariff FROM pro_preorders p JOIN users u ON u.id = p.user_id
                WHERE p.created_at < :end """ + internal), {"end": end})).all()
    finally:
        await engine.dispose()

    by_user_trips = {}
    for user_id, created in trips:
        by_user_trips.setdefault(user_id, []).append(_aware(created))
    order_by_user = {user_id: tariff for user_id, tariff in orders}

    keys = [k for k, _ in CHANNELS] + ["none"]
    data = {k: {"npep": 0, "nride": 0, "closed": 0, "open": 0, "active": 0, "preorder": 0,
                "monthly": 0, "yearly": 0, "paying": 0} for k in keys}
    for _bsid, ch in visits:
        data[ch if ch in data else "none"]["npep"] += 1
    for user_id, ch, first_summary in rider_rows:
        d = data[ch if ch in data else "none"]
        d["nride"] += 1
        if _aware(first_summary) + WINDOW <= end:
            d["closed"] += 1
            ts = by_user_trips.get(user_id, [])
            if ts and sum(1 for t in ts if t <= ts[0] + WINDOW) >= 3:
                d["active"] += 1
                tariff = order_by_user.get(user_id)
                if tariff:
                    d["preorder"] += 1
                    d["monthly" if tariff == "monthly_299" else "yearly"] += 1
        else:
            d["open"] += 1
    return data


def build_rows(data):
    cols = [(k, label) for k, label in CHANNELS]
    total = {f: sum(data[k][f] for k, _ in CHANNELS) for f in data["none"]}
    cells = [(label, data[k], k) for k, label in cols] + [("Итого", total, "total")]
    cells.append((DIAG[1], data[DIAG[0]], "none"))

    def ratio_rows(d, key):
        # Kрек определён только для 1-го круга: в остальных колонках — источник «н/п».
        krek = pct(data["circle2"]["npep"], d["nride"]) if key == "circle1" else "н/п"
        return [
            ("(1) Nезд / Nпер", pct(d["nride"], d["npep"])),
            ("(2) Nезд,закр / Nезд", pct(d["closed"], d["nride"])),
            ("(3) Nакт / Nезд,закр", pct(d["active"], d["closed"])),
            ("(4) x из n по «Про» (Nакт)", pct(d["preorder"], d["active"])),
            ("(5) Платящие / заявки", pct(d["paying"], d["preorder"])),
            ("(6) Kрек (рекомендации от 1-го круга)", krek),
        ]

    counters = [
        ("Nпер", "npep"), ("Nезд", "nride"), ("Nезд,закр (7 суток истекли)", "closed"),
        ("Открытые окна", "open"), ("Nакт", "active"), ("Заявки «Про» (x из n), всего", "preorder"),
        ("  — monthly_299", "monthly"), ("  — yearly_2490", "yearly"), ("Платящие", "paying"),
    ]
    header = ["Показатель"] + [name for name, _, _ in cells]
    rows = [[title] + [str(d[f]) for _, d, _ in cells] for title, f in counters]
    ratios = [ratio_rows(d, key) for _, d, key in cells]
    for i in range(6):
        rows.append([ratios[0][i][0]] + [r[i][1] for r in ratios])
    return header, rows


def render(header, rows, cutoff, exclude_internal):
    md = [f"Таблица Б.1 · срез на {cutoff:%Y-%m-%d}" + (" · внутренние аккаунты исключены" if exclude_internal else ""), "",
          "| " + " | ".join(header) + " |", "|" + "|".join(["---"] * len(header)) + "|"]
    md += ["| " + " | ".join(r) + " |" for r in rows]
    buf = io.StringIO()
    csv.writer(buf, lineterminator="\n").writerows([header] + rows)
    return "\n".join(md), buf.getvalue()


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--cutoff", required=True, help="Дата среза YYYY-MM-DD (включительно)")
    ap.add_argument("--exclude-internal", action="store_true", help="Исключить is_internal_test = TRUE")
    ap.add_argument("--csv", help="Путь для сохранения CSV (по умолчанию печатается после Markdown)")
    args = ap.parse_args(argv)
    url = os.getenv("DATABASE_URL", "").strip()
    if not url:
        sys.exit("DATABASE_URL не задан")
    cutoff = datetime.strptime(args.cutoff, "%Y-%m-%d").replace(tzinfo=timezone.utc)
    data = asyncio.run(collect(url, cutoff, args.exclude_internal))
    md, csv_text = render(*build_rows(data), cutoff, args.exclude_internal)
    print(md)
    if args.csv:
        with open(args.csv, "w", encoding="utf-8-sig", newline="") as f:
            f.write(csv_text)
    else:
        print("\n```csv\n" + csv_text + "```")


if __name__ == "__main__":
    main()
