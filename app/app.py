"""Vaccination Drive Tracker - Flask web application.

Run:  python app.py   then open http://127.0.0.1:5000
"""
import json
from datetime import date, timedelta
from decimal import Decimal

import pymysql
from flask import Flask, abort, flash, redirect, render_template, request, url_for

from config import SECRET_KEY
from db import close_db, db_error_message, execute, get_db, query, query_with_columns
from reports import REPORTS, REPORTS_BY_KEY

app = Flask(__name__)
app.secret_key = SECRET_KEY
app.teardown_appcontext(close_db)


# ---------------------------------------------------------------- helpers
@app.template_filter("d")
def fmt_date(value):
    return value.strftime("%d %b %Y") if value else "-"


@app.template_filter("t")
def fmt_time(value):
    """MySQL TIME columns arrive as timedelta; show them as HH:MM."""
    if isinstance(value, timedelta):
        minutes = int(value.total_seconds()) // 60
        return f"{minutes // 60:02d}:{minutes % 60:02d}"
    return str(value)[:5] if value else "-"


@app.template_filter("cell")
def fmt_cell(value):
    if isinstance(value, date):
        return fmt_date(value)
    if isinstance(value, timedelta):
        return fmt_time(value)
    return "-" if value is None else value


def to_json(data):
    def default(o):
        if isinstance(o, Decimal):
            return float(o)
        if isinstance(o, (date, timedelta)):
            return str(o)
        raise TypeError(type(o))
    return json.dumps(data, default=default)


def slot_key(centre_id, slot_date, slot_time):
    return f"{centre_id}|{slot_date}|{fmt_time(slot_time)}"


@app.context_processor
def inject_globals():
    return {"today": date.today(), "slot_key": slot_key}


@app.errorhandler(pymysql.err.OperationalError)
def db_unavailable(err):
    return render_template("db_error.html", message=db_error_message(err)), 500


# ---------------------------------------------------------------- dashboard
@app.route("/")
def dashboard():
    kpi = query("""
        SELECT (SELECT COUNT(*) FROM Citizen)                         AS registered,
               (SELECT COUNT(DISTINCT citizen_id) FROM Dose_Record)    AS vaccinated,
               (SELECT COUNT(*) FROM Dose_Record)                      AS doses,
               (SELECT COUNT(DISTINCT citizen_id) FROM fully_vaccinated_citizens) AS fully,
               (SELECT COUNT(*) FROM Appointment
                 WHERE status = 'Booked' AND slot_date >= CURDATE())   AS upcoming,
               (SELECT COUNT(*) FROM Drive
                 WHERE CURDATE() BETWEEN start_date AND end_date)      AS active_drives
    """, one=True)
    kpi["coverage"] = round(100 * kpi["vaccinated"] / kpi["registered"], 1) if kpi["registered"] else 0

    weekly = query("""
        SELECT DATE_SUB(date_given, INTERVAL WEEKDAY(date_given) DAY) AS week_start, COUNT(*) AS doses
        FROM Dose_Record GROUP BY week_start ORDER BY week_start
    """)
    by_vaccine = query("""
        SELECT v.vaccine_name, COUNT(d.record_id) AS doses
        FROM Vaccine v LEFT JOIN Dose_Record d ON d.vaccine_id = v.vaccine_id
        GROUP BY v.vaccine_id, v.vaccine_name ORDER BY doses DESC
    """)
    by_city = query("""
        SELECT c.city,
               ROUND(100 * COUNT(DISTINCT d.citizen_id) / COUNT(DISTINCT c.citizen_id), 1) AS coverage
        FROM Citizen c LEFT JOIN Dose_Record d ON d.citizen_id = c.citizen_id
        GROUP BY c.city ORDER BY coverage DESC
    """)
    age_rows = query("""
        SELECT cd.age_group, v.vaccine_id, v.vaccine_name, COUNT(*) AS doses
        FROM Dose_Record d
        JOIN citizen_details cd ON cd.citizen_id = d.citizen_id
        JOIN Vaccine v ON v.vaccine_id = d.vaccine_id
        GROUP BY cd.age_group, v.vaccine_id, v.vaccine_name
    """)
    vaccines = query("SELECT vaccine_id, vaccine_name FROM Vaccine ORDER BY vaccine_id")
    groups = ["0-17", "18-44", "45-59", "60+"]
    age_series = [
        {"name": v["vaccine_name"],
         "data": [next((r["doses"] for r in age_rows
                        if r["age_group"] == g and r["vaccine_id"] == v["vaccine_id"]), 0) for g in groups]}
        for v in vaccines
    ]

    overdue = query("""
        SELECT n.citizen_id, n.full_name, n.vaccine_name, n.doses_taken, n.next_due_on,
               DATEDIFF(CURDATE(), n.next_due_on) AS days_overdue
        FROM next_dose_due n
        WHERE n.next_due_on < CURDATE()
          AND NOT EXISTS (SELECT 1 FROM Appointment a
                          JOIN Slot s ON s.centre_id = a.centre_id AND s.slot_date = a.slot_date
                                     AND s.slot_time = a.slot_time
                          WHERE a.citizen_id = n.citizen_id AND s.vaccine_id = n.vaccine_id
                            AND a.status = 'Booked')
        ORDER BY days_overdue DESC
    """)
    stock_alerts = query("""
        SELECT vc.centre_name, v.vaccine_name, cs.batch_no, cs.quantity, cs.expiry_date
        FROM Centre_Stock cs
        JOIN Vaccination_Centre vc ON vc.centre_id = cs.centre_id
        JOIN Vaccine v ON v.vaccine_id = cs.vaccine_id
        WHERE cs.quantity BETWEEN 1 AND 9
           OR (cs.quantity > 0 AND cs.expiry_date <= CURDATE() + INTERVAL 60 DAY)
        ORDER BY cs.expiry_date, cs.quantity
    """)

    charts = {
        "weekly": {"labels": [fmt_date(r["week_start"]) for r in weekly], "data": [r["doses"] for r in weekly]},
        "vaccine": {"labels": [r["vaccine_name"] for r in by_vaccine], "data": [r["doses"] for r in by_vaccine]},
        "city": {"labels": [r["city"] for r in by_city], "data": [r["coverage"] for r in by_city]},
        "age": {"labels": groups, "series": age_series},
    }
    return render_template("dashboard.html", kpi=kpi, charts=to_json(charts),
                           overdue=overdue, stock_alerts=stock_alerts)


# ---------------------------------------------------------------- citizens
@app.route("/citizens")
def citizens():
    search = request.args.get("q", "").strip()
    sql = """
        SELECT cd.citizen_id, cd.full_name, cd.gender, cd.age, cd.city, cd.registered_on,
               (SELECT COUNT(*) FROM Dose_Record d WHERE d.citizen_id = cd.citizen_id) AS doses
        FROM citizen_details cd JOIN Citizen c ON c.citizen_id = cd.citizen_id
    """
    args = None
    if search:
        sql += " WHERE cd.full_name LIKE %s OR c.aadhaar_no LIKE %s OR cd.city LIKE %s"
        like = f"%{search}%"
        args = (like, like, like)
    sql += " ORDER BY cd.citizen_id DESC"
    return render_template("citizens.html", rows=query(sql, args), search=search)


@app.route("/citizens/new", methods=["GET", "POST"])
def citizen_new():
    form = request.form
    if request.method == "POST":
        phones = [p.strip() for p in (form.get("phone1", ""), form.get("phone2", "")) if p.strip()]
        db = get_db()
        try:
            with db.cursor() as cur:
                cur.execute("""
                    INSERT INTO Citizen (aadhaar_no, first_name, last_name, dob, gender,
                                         street, city, pincode, registered_on)
                    VALUES (%s, %s, %s, %s, %s, %s, %s, %s, CURDATE())
                """, (form["aadhaar_no"].strip(), form["first_name"].strip(),
                      form.get("last_name", "").strip() or None, form["dob"], form["gender"],
                      form.get("street", "").strip() or None, form["city"].strip(), form["pincode"].strip()))
                new_id = cur.lastrowid
                for p in phones:
                    cur.execute("INSERT INTO Citizen_Phone (citizen_id, phone_no) VALUES (%s, %s)", (new_id, p))
            db.commit()
        except pymysql.MySQLError as err:
            db.rollback()
            flash(f"Could not register citizen: {db_error_message(err)}", "danger")
            return render_template("citizen_form.html", form=form)
        flash("Citizen registered successfully.", "success")
        return redirect(url_for("citizen_detail", citizen_id=new_id))
    return render_template("citizen_form.html", form=form)


@app.route("/citizens/<int:citizen_id>")
def citizen_detail(citizen_id):
    citizen = query("""
        SELECT c.*, cd.full_name, cd.age, cd.age_group
        FROM Citizen c JOIN citizen_details cd ON cd.citizen_id = c.citizen_id
        WHERE c.citizen_id = %s
    """, (citizen_id,), one=True)
    if not citizen:
        abort(404)
    phones = query("SELECT phone_no FROM Citizen_Phone WHERE citizen_id = %s", (citizen_id,))
    doses = query("""
        SELECT d.record_id, v.vaccine_name, d.dose_number, d.date_given, vc.centre_name,
               hw.worker_name, d.batch_no,
               (SELECT GROUP_CONCAT(CONCAT(ae.severity, ': ', ae.symptoms) SEPARATOR '; ')
                FROM Adverse_Event ae WHERE ae.record_id = d.record_id) AS adverse
        FROM Dose_Record d
        JOIN Vaccine v             ON v.vaccine_id = d.vaccine_id
        JOIN Vaccination_Centre vc ON vc.centre_id = d.centre_id
        JOIN Health_Worker hw      ON hw.worker_id = d.worker_id
        WHERE d.citizen_id = %s
        ORDER BY d.date_given
    """, (citizen_id,))
    appointments = query("""
        SELECT a.appt_id, a.slot_date, a.slot_time, a.dose_number, a.status,
               vc.centre_name, v.vaccine_name
        FROM Appointment a
        JOIN Slot s ON s.centre_id = a.centre_id AND s.slot_date = a.slot_date AND s.slot_time = a.slot_time
        JOIN Vaccine v ON v.vaccine_id = s.vaccine_id
        JOIN Vaccination_Centre vc ON vc.centre_id = a.centre_id
        WHERE a.citizen_id = %s
        ORDER BY a.slot_date DESC
    """, (citizen_id,))
    eligibility = []
    for v in query("SELECT vaccine_id, vaccine_name FROM Vaccine ORDER BY vaccine_id"):
        row = query("CALL check_eligibility(%s, %s)", (citizen_id, v["vaccine_id"]), one=True)
        row["vaccine_name"] = v["vaccine_name"]
        eligibility.append(row)
    return render_template("citizen_detail.html", c=citizen, phones=phones, doses=doses,
                           appointments=appointments, eligibility=eligibility)


# ---------------------------------------------------------------- booking
@app.route("/book", methods=["GET", "POST"])
def book():
    if request.method == "POST":
        citizen_id = int(request.form["citizen_id"])
        vaccine_id = int(request.form["vaccine_id"])
        if not request.form.get("slot"):
            flash("Please choose a slot.", "warning")
            return redirect(url_for("book", citizen_id=citizen_id, vaccine_id=vaccine_id))
        centre_id, slot_date, slot_time = request.form["slot"].split("|")

        elig = query("CALL check_eligibility(%s, %s)", (citizen_id, vaccine_id), one=True)
        if elig["status"].startswith(("Not eligible", "Fully")):
            flash(f"Cannot book: {elig['status']}.", "danger")
            return redirect(url_for("book", citizen_id=citizen_id, vaccine_id=vaccine_id))
        if elig["next_due_on"] and str(elig["next_due_on"]) > slot_date:
            flash(f"Cannot book: {elig['status']} - choose a slot on or after that date.", "danger")
            return redirect(url_for("book", citizen_id=citizen_id, vaccine_id=vaccine_id))
        try:
            appt_id = execute("""
                INSERT INTO Appointment (citizen_id, centre_id, slot_date, slot_time, dose_number)
                VALUES (%s, %s, %s, %s, %s)
            """, (citizen_id, centre_id, slot_date, slot_time, elig["doses_taken"] + 1))
        except pymysql.MySQLError as err:
            flash(db_error_message(err), "danger")
            return redirect(url_for("book", citizen_id=citizen_id, vaccine_id=vaccine_id))
        flash(f"Appointment #{appt_id} booked for dose {elig['doses_taken'] + 1}.", "success")
        return redirect(url_for("citizen_detail", citizen_id=citizen_id))

    citizen_id = request.args.get("citizen_id", type=int)
    vaccine_id = request.args.get("vaccine_id", type=int)
    people = query("SELECT citizen_id, full_name, age, city FROM citizen_details ORDER BY full_name")
    vaccines = query("SELECT * FROM Vaccine ORDER BY vaccine_name")
    eligibility, slots, citizen = None, [], None
    if citizen_id and vaccine_id:
        citizen = query("SELECT * FROM citizen_details WHERE citizen_id = %s", (citizen_id,), one=True)
        eligibility = query("CALL check_eligibility(%s, %s)", (citizen_id, vaccine_id), one=True)
        slots = query("""
            SELECT s.centre_id, s.slot_date, s.slot_time, s.capacity, s.booked_count,
                   s.capacity - s.booked_count AS seats_left,
                   vc.centre_name, vc.city, vc.centre_type, dr.drive_name
            FROM Slot s
            JOIN Vaccination_Centre vc ON vc.centre_id = s.centre_id
            LEFT JOIN Drive dr ON dr.drive_id = s.drive_id
            WHERE s.vaccine_id = %s AND s.slot_date >= CURDATE() AND s.booked_count < s.capacity
            ORDER BY (vc.city = %s) DESC, s.slot_date, s.slot_time
        """, (vaccine_id, citizen["city"] if citizen else ""))
    return render_template("book.html", people=people, vaccines=vaccines, citizen_id=citizen_id,
                           vaccine_id=vaccine_id, eligibility=eligibility, slots=slots, citizen=citizen)


# ---------------------------------------------------------------- appointments
@app.route("/appointments")
def appointments():
    status = request.args.get("status", "Booked")
    sql = """
        SELECT a.appt_id, a.citizen_id, cd.full_name, a.slot_date, a.slot_time, a.dose_number,
               a.status, vc.centre_name, v.vaccine_name
        FROM Appointment a
        JOIN citizen_details cd    ON cd.citizen_id = a.citizen_id
        JOIN Vaccination_Centre vc ON vc.centre_id = a.centre_id
        JOIN Slot s    ON s.centre_id = a.centre_id AND s.slot_date = a.slot_date AND s.slot_time = a.slot_time
        JOIN Vaccine v ON v.vaccine_id = s.vaccine_id
    """
    args = None
    if status != "All":
        sql += " WHERE a.status = %s"
        args = (status,)
    sql += " ORDER BY a.slot_date " + ("ASC" if status == "Booked" else "DESC") + ", a.slot_time"
    return render_template("appointments.html", rows=query(sql, args), status=status)


@app.route("/appointments/<int:appt_id>/status", methods=["POST"])
def appointment_status(appt_id):
    new_status = request.form["status"]
    if new_status not in ("No-show", "Cancelled"):
        abort(400)
    execute("UPDATE Appointment SET status = %s WHERE appt_id = %s AND status = 'Booked'",
            (new_status, appt_id))
    flash(f"Appointment #{appt_id} marked as {new_status}.", "info")
    return redirect(request.referrer or url_for("appointments"))


@app.route("/appointments/<int:appt_id>/dose", methods=["GET", "POST"])
def record_dose(appt_id):
    appt = query("""
        SELECT a.*, cd.full_name, s.vaccine_id, v.vaccine_name, vc.centre_name
        FROM Appointment a
        JOIN citizen_details cd ON cd.citizen_id = a.citizen_id
        JOIN Slot s ON s.centre_id = a.centre_id AND s.slot_date = a.slot_date AND s.slot_time = a.slot_time
        JOIN Vaccine v ON v.vaccine_id = s.vaccine_id
        JOIN Vaccination_Centre vc ON vc.centre_id = a.centre_id
        WHERE a.appt_id = %s
    """, (appt_id,), one=True)
    if not appt:
        abort(404)
    if appt["status"] != "Booked":
        flash(f"This appointment is already {appt['status']}.", "warning")
        return redirect(url_for("appointments"))

    if request.method == "POST":
        try:
            execute("""
                INSERT INTO Dose_Record (citizen_id, vaccine_id, dose_number, centre_id, batch_no,
                                         worker_id, appt_id, date_given)
                VALUES (%s, %s, %s, %s, %s, %s, %s, %s)
            """, (appt["citizen_id"], appt["vaccine_id"], appt["dose_number"], appt["centre_id"],
                  request.form["batch_no"], request.form["worker_id"], appt_id, request.form["date_given"]))
        except pymysql.MySQLError as err:
            flash(f"Dose not recorded: {db_error_message(err)}", "danger")
            return redirect(url_for("record_dose", appt_id=appt_id))
        flash("Dose recorded. Stock was reduced and the appointment marked Completed by the triggers.",
              "success")
        return redirect(url_for("citizen_detail", citizen_id=appt["citizen_id"]))

    workers = query("SELECT worker_id, worker_name, role FROM Health_Worker WHERE centre_id = %s ORDER BY role",
                    (appt["centre_id"],))
    batches = query("""
        SELECT batch_no, quantity, expiry_date FROM Centre_Stock
        WHERE centre_id = %s AND vaccine_id = %s AND quantity > 0 AND expiry_date >= CURDATE()
        ORDER BY expiry_date
    """, (appt["centre_id"], appt["vaccine_id"]))
    return render_template("record_dose.html", a=appt, workers=workers, batches=batches)


@app.route("/doses/<int:record_id>/adverse", methods=["GET", "POST"])
def adverse_event(record_id):
    dose = query("""
        SELECT d.*, cd.full_name, v.vaccine_name FROM Dose_Record d
        JOIN citizen_details cd ON cd.citizen_id = d.citizen_id
        JOIN Vaccine v ON v.vaccine_id = d.vaccine_id
        WHERE d.record_id = %s
    """, (record_id,), one=True)
    if not dose:
        abort(404)
    if request.method == "POST":
        try:
            execute("""
                INSERT INTO Adverse_Event (record_id, symptoms, severity, hospitalised, reported_on)
                VALUES (%s, %s, %s, %s, %s)
            """, (record_id, request.form["symptoms"].strip(), request.form["severity"],
                  1 if request.form.get("hospitalised") else 0, request.form["reported_on"]))
        except pymysql.MySQLError as err:
            flash(db_error_message(err), "danger")
            return redirect(url_for("adverse_event", record_id=record_id))
        flash("Adverse event reported.", "success")
        return redirect(url_for("citizen_detail", citizen_id=dose["citizen_id"]))
    return render_template("adverse_form.html", d=dose)


# ---------------------------------------------------------------- stock & slots
@app.route("/stock", methods=["GET", "POST"])
def stock():
    if request.method == "POST":
        f = request.form
        try:
            execute("""
                INSERT INTO Centre_Stock (centre_id, vaccine_id, batch_no, quantity, received_on, expiry_date)
                VALUES (%s, %s, %s, %s, %s, %s)
            """, (f["centre_id"], f["vaccine_id"], f["batch_no"].strip(), f["quantity"],
                  f["received_on"], f["expiry_date"]))
            flash("Stock batch added.", "success")
        except pymysql.MySQLError as err:
            flash(f"Could not add batch: {db_error_message(err)}", "danger")
        return redirect(url_for("stock"))
    rows = query("""
        SELECT vc.centre_name, v.vaccine_name, cs.batch_no, cs.quantity, cs.received_on, cs.expiry_date,
               DATEDIFF(cs.expiry_date, CURDATE()) AS days_left
        FROM Centre_Stock cs
        JOIN Vaccination_Centre vc ON vc.centre_id = cs.centre_id
        JOIN Vaccine v ON v.vaccine_id = cs.vaccine_id
        ORDER BY vc.centre_name, v.vaccine_name, cs.expiry_date
    """)
    return render_template("stock.html", rows=rows, centres=query("SELECT * FROM Vaccination_Centre"),
                           vaccines=query("SELECT * FROM Vaccine"))


@app.route("/slots", methods=["GET", "POST"])
def slots():
    if request.method == "POST":
        f = request.form
        try:
            execute("""
                INSERT INTO Slot (centre_id, slot_date, slot_time, vaccine_id, drive_id, capacity)
                VALUES (%s, %s, %s, %s, %s, %s)
            """, (f["centre_id"], f["slot_date"], f["slot_time"], f["vaccine_id"],
                  f.get("drive_id") or None, f["capacity"]))
            flash("Slot created.", "success")
        except pymysql.MySQLError as err:
            flash(f"Could not create slot: {db_error_message(err)}", "danger")
        return redirect(url_for("slots"))
    rows = query("""
        SELECT s.*, vc.centre_name, v.vaccine_name, dr.drive_name
        FROM Slot s
        JOIN Vaccination_Centre vc ON vc.centre_id = s.centre_id
        JOIN Vaccine v ON v.vaccine_id = s.vaccine_id
        LEFT JOIN Drive dr ON dr.drive_id = s.drive_id
        WHERE s.slot_date >= CURDATE()
        ORDER BY s.slot_date, s.slot_time, vc.centre_name
    """)
    return render_template("slots.html", rows=rows, centres=query("SELECT * FROM Vaccination_Centre"),
                           vaccines=query("SELECT * FROM Vaccine"), drives=query("SELECT * FROM Drive"))


# ---------------------------------------------------------------- reports
@app.route("/reports")
@app.route("/reports/<key>")
def reports(key=None):
    report = REPORTS_BY_KEY.get(key or REPORTS[0]["key"])
    if not report:
        abort(404)
    cols, rows = query_with_columns(report["sql"])
    return render_template("reports.html", reports=REPORTS, report=report, cols=cols, rows=rows)


if __name__ == "__main__":
    app.run(debug=True)
