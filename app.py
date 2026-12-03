import os
import sys
import time
from datetime import date, timedelta
from functools import wraps

import psycopg
import psycopg.sql
import psycopg.conninfo
from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool
from flask import (Flask, render_template, request, redirect, url_for,
                   flash, session, abort)
from werkzeug.security import generate_password_hash, check_password_hash

app = Flask(__name__)
app.secret_key = os.environ.get("SECRET_KEY", "dev-secret-key")

# Строка подключения. По умолчанию — стандартный пользователь postgres с паролем postgres.
# Если пароль другой, задайте переменную окружения DATABASE_URL или поменяйте строку ниже.
DATABASE_URL = os.environ.get(
    "DATABASE_URL", "postgresql://postgres:postgres@localhost:5432/hotel")

DB_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "db")

pool = ConnectionPool(DATABASE_URL, min_size=1, max_size=10,
                      kwargs={"row_factory": dict_row}, open=False)

STATUS_NAMES = {
    "booked": "забронировано",
    "checked_in": "проживает",
    "checked_out": "выехал",
    "cancelled": "отменено",
}


# ---------------------------------------------------------------- helpers
def query(sql, params=None, one=False):
    with pool.connection() as conn:
        cur = conn.execute(sql, params)
        rows = cur.fetchall() if cur.description else []
    return (rows[0] if rows else None) if one else rows


def execute(sql, params=None):
    """Выполнить изменяющий запрос. Ошибки СУБД (в т.ч. из триггеров)
    показываются пользователю. Возвращает строку RETURNING, True или False."""
    try:
        with pool.connection() as conn:
            cur = conn.execute(sql, params)
            return (cur.fetchone() if cur.description else True) or True
    except psycopg.errors.ExclusionViolation:
        flash("Номер уже занят на эти даты", "error")
    except psycopg.errors.UniqueViolation:
        flash("Запись с такими данными уже существует", "error")
    except psycopg.errors.ForeignKeyViolation:
        flash("Нельзя удалить: на запись ссылаются другие данные", "error")
    except psycopg.errors.CheckViolation as e:
        flash(f"Нарушено ограничение: {e.diag.constraint_name}", "error")
    except psycopg.errors.RaiseException as e:
        flash(e.diag.message_primary, "error")
    except psycopg.Error as e:
        flash(f"Ошибка базы данных: {e.diag.message_primary}", "error")
    return False


def login_required(f):
    @wraps(f)
    def wrapper(*args, **kwargs):
        if not session.get("user"):
            return redirect(url_for("login", next=request.path))
        return f(*args, **kwargs)
    return wrapper


def none_if_empty(v):
    v = (v or "").strip()
    return v or None


def parse_date(v, default=None):
    try:
        return date.fromisoformat(v)
    except (TypeError, ValueError):
        return default


@app.template_filter("money")
def money(v):
    return f"{v:,.0f}".replace(",", " ") + " ₽"


@app.template_filter("d")
def fmt_date(v):
    return v.strftime("%d.%m.%Y") if v else "—"


@app.context_processor
def inject():
    return {"user": session.get("user"), "today": date.today(), "STATUS": STATUS_NAMES}


def ensure_database():
    """Создать базу данных, если её ещё нет (подключаемся к служебной БД postgres)."""
    info = psycopg.conninfo.conninfo_to_dict(DATABASE_URL)
    dbname = info.get("dbname", "hotel")
    admin_url = psycopg.conninfo.make_conninfo(DATABASE_URL, dbname="postgres")
    with psycopg.connect(admin_url, autocommit=True) as conn:
        if "--reset" in sys.argv:
            print(f"Удаляю базу данных «{dbname}» (--reset)...", flush=True)
            conn.execute(psycopg.sql.SQL("DROP DATABASE IF EXISTS {} WITH (FORCE)")
                         .format(psycopg.sql.Identifier(dbname)))
        exists =conn.execute("SELECT 1 FROM pg_database WHERE datname = %s", (dbname,)).fetchone()
        if not exists:
            print(f"Создаю базу данных «{dbname}»...", flush=True)
            conn.execute(psycopg.sql.SQL("CREATE DATABASE {}").format(psycopg.sql.Identifier(dbname)))


def ensure_schema():
    """Если таблиц нет — выполнить db/01_schema.sql и db/02_seed.sql."""
    with pool.connection() as conn:
        if conn.execute("SELECT to_regclass('public.bookings') AS t").fetchone()["t"]:
            return
        print("Создаю таблицы и заполняю тестовыми данными...", flush=True)
        for name in ("01_schema.sql", "02_seed.sql"):
            with open(os.path.join(DB_DIR, name), encoding="utf-8") as f:
                conn.execute(f.read())


def init_app():
    for attempt in range(10):
        try:
            ensure_database()
            pool.open(wait=True, timeout=5)
            break
        except Exception as e:
            print(f"Не удаётся подключиться к PostgreSQL ({attempt + 1}/10): {e}", flush=True)
            time.sleep(2)
    else:
        raise SystemExit("PostgreSQL недоступен. Проверьте, что он запущен, и DATABASE_URL.")
    ensure_schema()
    query("""INSERT INTO users (username, password_hash, role)
             VALUES ('admin', %s, 'admin') ON CONFLICT (username) DO NOTHING""",
          (generate_password_hash(os.environ.get("ADMIN_PASSWORD", "admin")),))


# ---------------------------------------------------------------- auth
@app.route("/login", methods=["GET", "POST"])
def login():
    if request.method == "POST":
        u = query("SELECT * FROM users WHERE username = %s",
                  (request.form["username"],), one=True)
        if u and check_password_hash(u["password_hash"], request.form["password"]):
            session["user"] = {"id": u["id"], "username": u["username"], "role": u["role"]}
            return redirect(request.args.get("next") or url_for("index"))
        flash("Неверный логин или пароль", "error")
    return render_template("login.html")


@app.route("/logout")
def logout():
    session.clear()
    return redirect(url_for("login"))


# ---------------------------------------------------------------- dashboard
@app.route("/")
@login_required
def index():
    stats = query("""
        SELECT (SELECT count(*) FROM rooms)                                   AS rooms,
               (SELECT count(*) FROM v_rooms_today WHERE state = 'occupied')  AS occupied,
               (SELECT count(*) FROM v_rooms_today WHERE state = 'free')      AS free,
               (SELECT count(*) FROM v_rooms_today WHERE state = 'repair')    AS repair,
               (SELECT count(*) FROM bookings
                 WHERE status = 'booked' AND check_in = CURRENT_DATE)         AS arrivals,
               (SELECT count(*) FROM bookings
                 WHERE status = 'checked_in' AND check_out <= CURRENT_DATE)   AS departures,
               (SELECT count(*) FROM guests)                                  AS guests
    """, one=True)
    arrivals = query("""SELECT * FROM v_bookings WHERE status = 'booked'
                        AND check_in <= CURRENT_DATE + 1 ORDER BY check_in, room_number""")
    departures = query("""SELECT * FROM v_bookings WHERE status = 'checked_in'
                          AND check_out <= CURRENT_DATE + 1 ORDER BY check_out, room_number""")
    revenue = query("SELECT * FROM v_revenue_monthly LIMIT 6")
    types = query("SELECT * FROM v_type_stats")
    return render_template("index.html", stats=stats, arrivals=arrivals,
                           departures=departures, revenue=revenue, types=types)


# ---------------------------------------------------------------- rooms
@app.route("/rooms")
@login_required
def rooms():
    state = request.args.get("state", "")
    sql = "SELECT * FROM v_rooms_today"
    params = []
    if state:
        sql += " WHERE state = %s"
        params.append(state)
    sql += " ORDER BY number"
    return render_template("rooms.html", rooms=query(sql, params), state=state)


@app.route("/rooms/<int:room_id>")
@login_required
def room_detail(room_id):
    room = query("SELECT * FROM v_rooms_today WHERE id = %s", (room_id,), one=True)
    if not room:
        abort(404)
    bookings = query("SELECT * FROM v_bookings WHERE room_id = %s ORDER BY check_in DESC",
                     (room_id,))
    return render_template("room_detail.html", room=room, bookings=bookings,
                           types=query("SELECT * FROM room_types ORDER BY price_per_night"))


@app.route("/rooms/new", methods=["POST"])
@login_required
def room_new():
    f = request.form
    row = execute("INSERT INTO rooms (number, floor, type_id) VALUES (%s, %s, %s) RETURNING id",
                  (f["number"].strip(), f.get("floor", type=int), f.get("type_id", type=int)))
    if row:
        flash("Номер добавлен", "ok")
    return redirect(url_for("room_types"))


@app.route("/rooms/<int:room_id>/edit", methods=["POST"])
@login_required
def room_edit(room_id):
    f = request.form
    if execute("UPDATE rooms SET number=%s, floor=%s, type_id=%s, status=%s WHERE id=%s",
               (f["number"].strip(), f.get("floor", type=int), f.get("type_id", type=int),
                f["status"], room_id)):
        flash("Номер обновлён", "ok")
    return redirect(url_for("room_detail", room_id=room_id))


@app.route("/rooms/<int:room_id>/delete", methods=["POST"])
@login_required
def room_delete(room_id):
    if execute("DELETE FROM rooms WHERE id = %s", (room_id,)):
        flash("Номер удалён", "ok")
        return redirect(url_for("rooms"))
    return redirect(url_for("room_detail", room_id=room_id))


@app.route("/room-types", methods=["GET", "POST"])
@login_required
def room_types():
    if request.method == "POST":
        f = request.form
        if execute("""INSERT INTO room_types (name, capacity, price_per_night, description)
                      VALUES (%s, %s, %s, %s)""",
                   (f["name"].strip(), f.get("capacity", type=int),
                    f.get("price_per_night", type=float), none_if_empty(f.get("description")))):
            flash("Категория добавлена", "ok")
        return redirect(url_for("room_types"))
    return render_template("room_types.html", types=query("SELECT * FROM v_type_stats"))


@app.route("/room-types/<int:type_id>/price", methods=["POST"])
@login_required
def room_type_price(type_id):
    if execute("UPDATE room_types SET price_per_night = %s WHERE id = %s",
               (request.form.get("price_per_night", type=float), type_id)):
        flash("Цена изменена (на существующие брони не влияет)", "ok")
    return redirect(url_for("room_types"))


# ---------------------------------------------------------------- search & booking
@app.route("/search")
@login_required
def search():
    d_from = parse_date(request.args.get("from"), date.today())
    d_to = parse_date(request.args.get("to"), d_from + timedelta(days=2))
    guests_n = request.args.get("guests", 1, type=int)
    results = None
    if "from" in request.args:
        if d_to <= d_from:
            flash("Дата выезда должна быть позже даты заезда", "error")
        else:
            results = query("SELECT * FROM free_rooms(%s, %s, %s)", (d_from, d_to, guests_n))
    guests = query("SELECT id, full_name, passport FROM guests ORDER BY full_name")
    return render_template("search.html", d_from=d_from, d_to=d_to, guests_n=guests_n,
                           results=results, guests=guests,
                           nights=(d_to - d_from).days)


@app.route("/bookings/new", methods=["POST"])
@login_required
def booking_new():
    f = request.form
    row = execute("""INSERT INTO bookings (room_id, guest_id, check_in, check_out, guests_count)
                     VALUES (%s, %s, %s, %s, %s) RETURNING id""",
                  (f.get("room_id", type=int), f.get("guest_id", type=int),
                   f.get("check_in"), f.get("check_out"), f.get("guests_count", 1, type=int)))
    if row:
        flash("Бронирование создано", "ok")
        return redirect(url_for("booking_detail", booking_id=row["id"]))
    return redirect(request.referrer or url_for("search"))


@app.route("/bookings")
@login_required
def bookings():
    status = request.args.get("status", "active")
    where = {
        "active": "status IN ('booked', 'checked_in')",
        "booked": "status = 'booked'",
        "checked_in": "status = 'checked_in'",
        "checked_out": "status = 'checked_out'",
        "cancelled": "status = 'cancelled'",
        "all": "TRUE",
    }.get(status, "TRUE")
    order = "check_in DESC" if status in ("checked_out", "all", "cancelled") else "check_in"
    rows = query(f"SELECT * FROM v_bookings WHERE {where} ORDER BY {order}")
    return render_template("bookings.html", bookings=rows, status=status)


@app.route("/bookings/<int:booking_id>")
@login_required
def booking_detail(booking_id):
    b = query("SELECT * FROM v_bookings WHERE id = %s", (booking_id,), one=True)
    if not b:
        abort(404)
    items = query("""SELECT bs.*, s.name FROM booking_services bs
                     JOIN services s ON s.id = bs.service_id
                     WHERE bs.booking_id = %s ORDER BY bs.added_at""", (booking_id,))
    services = query("SELECT * FROM services ORDER BY name")
    return render_template("booking_detail.html", b=b, items=items, services=services)


@app.route("/bookings/<int:booking_id>/status", methods=["POST"])
@login_required
def booking_status(booking_id):
    new = request.form["status"]
    if execute("UPDATE bookings SET status = %s WHERE id = %s", (new, booking_id)):
        flash({"checked_in": "Гость заселён", "checked_out": "Гость выселен",
               "cancelled": "Бронь отменена"}.get(new, "Статус изменён"), "ok")
    return redirect(request.referrer or url_for("booking_detail", booking_id=booking_id))


@app.route("/bookings/<int:booking_id>/services", methods=["POST"])
@login_required
def booking_add_service(booking_id):
    if execute("INSERT INTO booking_services (booking_id, service_id, quantity) VALUES (%s, %s, %s)",
               (booking_id, request.form.get("service_id", type=int),
                request.form.get("quantity", 1, type=int))):
        flash("Услуга добавлена", "ok")
    return redirect(url_for("booking_detail", booking_id=booking_id))


@app.route("/booking-services/<int:item_id>/delete", methods=["POST"])
@login_required
def booking_remove_service(item_id):
    row = execute("""DELETE FROM booking_services bs USING bookings b
                     WHERE bs.id = %s AND b.id = bs.booking_id
                       AND b.status IN ('booked', 'checked_in')
                     RETURNING bs.booking_id""", (item_id,))
    if isinstance(row, dict):
        flash("Услуга удалена", "ok")
        return redirect(url_for("booking_detail", booking_id=row["booking_id"]))
    flash("Удалить услугу можно только у активной брони", "error")
    return redirect(request.referrer or url_for("bookings"))


# ---------------------------------------------------------------- guests
@app.route("/guests", methods=["GET", "POST"])
@login_required
def guests():
    if request.method == "POST":
        f = request.form
        row = execute("""INSERT INTO guests (full_name, passport, birth_date, phone, email)
                         VALUES (%s, %s, %s, %s, %s) RETURNING id""",
                      (f["full_name"].strip(), f["passport"].strip(),
                       none_if_empty(f.get("birth_date")),
                       none_if_empty(f.get("phone")), none_if_empty(f.get("email"))))
        if row:
            flash("Гость добавлен", "ok")
            return redirect(url_for("guest_detail", guest_id=row["id"]))
        return redirect(url_for("guests"))
    q = request.args.get("q", "").strip()
    rows = query("""
        SELECT g.*,
               count(b.id) FILTER (WHERE b.status = 'checked_out') AS visits,
               bool_or(b.status = 'checked_in')                    AS staying
          FROM guests g LEFT JOIN bookings b ON b.guest_id = g.id
         WHERE %(q)s = '' OR g.full_name ILIKE %(like)s OR g.passport ILIKE %(like)s
               OR g.phone ILIKE %(like)s
         GROUP BY g.id ORDER BY g.full_name""", {"q": q, "like": f"%{q}%"})
    return render_template("guests.html", guests=rows, q=q)


@app.route("/guests/<int:guest_id>")
@login_required
def guest_detail(guest_id):
    g = query("SELECT * FROM guests WHERE id = %s", (guest_id,), one=True)
    if not g:
        abort(404)
    stats = query("SELECT * FROM guest_stats(%s)", (guest_id,), one=True)
    bookings = query("SELECT * FROM v_bookings WHERE guest_id = %s ORDER BY check_in DESC",
                     (guest_id,))
    return render_template("guest_detail.html", g=g, stats=stats, bookings=bookings)


@app.route("/guests/<int:guest_id>/edit", methods=["POST"])
@login_required
def guest_edit(guest_id):
    f = request.form
    if execute("""UPDATE guests SET full_name=%s, passport=%s, birth_date=%s, phone=%s, email=%s
                  WHERE id=%s""",
               (f["full_name"].strip(), f["passport"].strip(), none_if_empty(f.get("birth_date")),
                none_if_empty(f.get("phone")), none_if_empty(f.get("email")), guest_id)):
        flash("Данные гостя обновлены", "ok")
    return redirect(url_for("guest_detail", guest_id=guest_id))


@app.route("/guests/<int:guest_id>/delete", methods=["POST"])
@login_required
def guest_delete(guest_id):
    if execute("DELETE FROM guests WHERE id = %s", (guest_id,)):
        flash("Гость удалён", "ok")
        return redirect(url_for("guests"))
    return redirect(url_for("guest_detail", guest_id=guest_id))


# ---------------------------------------------------------------- services
@app.route("/services", methods=["GET", "POST"])
@login_required
def services():
    if request.method == "POST":
        if execute("INSERT INTO services (name, price) VALUES (%s, %s)",
                   (request.form["name"].strip(), request.form.get("price", type=float))):
            flash("Услуга добавлена", "ok")
        return redirect(url_for("services"))
    rows = query("""SELECT s.*, COALESCE(sum(bs.quantity), 0) AS sold,
                           COALESCE(sum(bs.quantity * bs.price), 0) AS revenue
                      FROM services s LEFT JOIN booking_services bs ON bs.service_id = s.id
                     GROUP BY s.id ORDER BY s.name""")
    return render_template("services.html", services=rows)


@app.errorhandler(404)
def not_found(_):
    return render_template("error.html", code=404, msg="Страница не найдена"), 404


init_app()

if __name__ == "__main__":
    print("Сайт запущен: http://127.0.0.1:8000  (логин admin / admin)", flush=True)
    app.run(host="127.0.0.1", port=8000, debug=False)
