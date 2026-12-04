"""Transfer one Sese snapshot over verified TLS using psycopg 3.

Supply two owner-only connection files (mode 0600) containing a PostgreSQL URI.
Use a direct project host or the Supabase session pooler on port 5432 with
postgres.<project-ref>. Supply the official database CA with --ca-file or sslrootcert if needed.
The default performs a preflight. --apply verifies the destination again and
commits one transaction. Keep the destination offline. Stop source writes
during the final snapshot and cutover if changes after the snapshot must move.
"""

import argparse
from dataclasses import dataclass
from decimal import Decimal
import graphlib
import json
import logging
import os
from pathlib import Path
import re
import resource
import stat
import sys

import psycopg
from psycopg import sql
from psycopg.conninfo import conninfo_to_dict


SOURCE = "ujclifehtfrxtrijlaia"
TARGET = "yypzjpoclkaoxpnawuoj"
SOURCE_MEDIA = f"https://{SOURCE}.supabase.co/storage/v1/object/public/editorial/"
TARGET_MEDIA = f"https://{TARGET}.supabase.co/storage/v1/object/public/editorial/"
LAYOUT = "cd0f8701648db1a5adaafd7edae2224d7a2e8843856b0e2736359faa344b3681"
EXCLUDED = {
    "private.release_settings", "private.device_provisioning_limit",
    "private.password_account_limits", "private.password_link_leases",
}
SEED_TABLES = {
    "auth.users", "public.profiles", "public.catalog", "public.comments",
    "private.short_editorial_baselines",
}
REPLAY_TRIGGERS = {
    "public.blocks": ("block_notify", "block_set_label"),
    "public.reports": ("report_hide_video", "report_receipt"),
}
TOKEN_RESET = {
    "confirmation_token": "", "confirmation_sent_at": None,
    "recovery_token": "", "recovery_sent_at": None,
    "email_change_token_current": "", "email_change_token_new": "", "email_change": "",
    "email_change_sent_at": None, "email_change_confirm_status": 0,
    "phone_change": "", "phone_change_token": "", "phone_change_sent_at": None,
    "reauthentication_token": "", "reauthentication_sent_at": None,
}
AUTH_EPHEMERAL = {
    "sessions", "refresh_tokens", "flow_state", "one_time_tokens", "mfa_amr_claims",
    "mfa_challenges", "saml_relay_states", "webauthn_challenges", "oauth_client_states",
}
AUTH_SETUP = {"instances", "schema_migrations", "audit_log_entries"}
SELECTED = """(n.nspname in ('private','public') or
                 (n.nspname='auth' and c.relname in ('users','identities')))"""
MAX_SNAPSHOT_BYTES = 100_000_000


class Stop(Exception):
    """A diagnostic that contains no credentials, row contents or connection data."""


def require(condition, message):
    if not condition:
        raise Stop(message)


def qualified(name):
    return sql.Identifier(*name.split("."))


def config(path, project):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as stream:
        info = os.fstat(stream.fileno())
        require(stat.S_ISREG(info.st_mode) and stat.S_IMODE(info.st_mode) == 0o600
                and info.st_uid == os.getuid() and info.st_nlink == 1,
                "Connection files must be regular owner-only 0600 files.")
        data = stream.read(16_385)
    require(len(data) <= 16_384, "Oversize connection file.")
    values = conninfo_to_dict(data.decode("utf-8").strip())
    require(set(values) <= {"host", "port", "user", "password", "dbname", "sslmode", "sslrootcert"},
            "Unexpected connection setting.")
    host, user = values.get("host", ""), values.get("user", "")
    direct = host == f"db.{project}.supabase.co" and user == "postgres"
    pool = re.fullmatch(r"aws-[0-9]+-[a-z0-9-]+\.pooler\.supabase\.com", host) and user == "postgres." + project
    require((direct or pool) and values.get("port", "5432") == "5432"
            and values.get("dbname", "postgres") == "postgres" and values.get("password"),
            "Connection does not identify the expected project, session port and database.")
    values.update(sslmode="verify-full", dbname="postgres", port="5432", connect_timeout=15,
                  application_name="sese_company_transfer")
    values.setdefault("sslrootcert", "system")
    return values


def check_auth_state(db, target):
    tables = db.execute("""
        select relname from pg_class where relnamespace='auth'::regnamespace
        and relkind in ('r','p') order by relname
    """).fetchall()
    for (name,) in tables:
        if name in AUTH_SETUP or name in {"users", "identities"}:
            continue
        if not target and name in AUTH_EPHEMERAL:
            continue
        count = db.execute(sql.SQL("select count(*) from {}").format(sql.Identifier("auth", name))).fetchone()[0]
        require(count == 0, f"Unsupported active Auth state in auth.{name} ({count} rows).")
    unsupported = db.execute("""
        select exists(select from auth.users where is_sso_user or is_anonymous or is_super_admin
            or (instance_id is not null and instance_id <> '00000000-0000-0000-0000-000000000000'))
            or exists(select from auth.identities where provider <> 'email')
    """).fetchone()[0]
    require(not unsupported, "An Auth provider or account requires separate migration.")
    if target:
        fields = [name for name, value in TOKEN_RESET.items() if value == ""]
        checks = [sql.SQL("nullif({},'') is not null").format(sql.Identifier(name)) for name in fields]
        pending = db.execute(sql.SQL("select exists(select from auth.users where {})").format(
            sql.SQL(" or ").join(checks))).fetchone()[0]
        require(not pending, "The destination has pending Auth credentials.")


def reset_destination_tokens(db):
    # Existing verified records may have NULL token defaults or historical send
    # timestamps. The row snapshot masks these fields on both connections.
    values = json.dumps(TOKEN_RESET)
    fields = sql.SQL(",").join(sql.SQL("{c}=v.{c}").format(c=sql.Identifier(name))
                               for name in TOKEN_RESET)
    db.execute(sql.SQL("""update auth.users u set {}
        from jsonb_populate_record(null::auth.users,%s::jsonb) v
        where not (to_jsonb(u) @> %s::jsonb)""").format(fields), (values, values))


def confirm_destination_tokens(db):
    cleared = db.execute("""select not exists(select from auth.users u
        where not (to_jsonb(u) @> %s::jsonb))""", (json.dumps(TOKEN_RESET),)).fetchone()[0]
    require(cleared, "Transient Auth fields were not reset.")


def schema(db):
    layout = db.execute("""
        select encode(sha256(convert_to(string_agg(concat_ws('|',n.nspname,c.relname,
            a.attname,format_type(a.atttypid,a.atttypmod),a.attnotnull::text,
            a.attidentity::text,a.attgenerated::text), E'\\n'
            order by n.nspname collate "C",c.relname collate "C",a.attnum),'UTF8')),'hex')
        from pg_class c join pg_namespace n on n.oid=c.relnamespace
        join pg_attribute a on a.attrelid=c.oid and a.attnum>0 and not a.attisdropped
        where c.relkind in ('r','p') and """ + SELECTED).fetchone()[0]
    require(layout == LAYOUT, "The column layout differs from the reviewed Sese schema.")
    base = """ from pg_class c join pg_namespace n on n.oid=c.relnamespace """
    where = """ where c.relkind='r' and """ + SELECTED
    columns = db.execute("""
        select n.nspname||'.'||c.relname,a.attname::text,a.attgenerated::text,
               coalesce(pg_get_expr(d.adbin,d.adrelid),''),
               pg_get_serial_sequence(format('%I.%I',n.nspname,c.relname),a.attname)
        """ + base + """
        join pg_attribute a on a.attrelid=c.oid and a.attnum>0 and not a.attisdropped
        left join pg_attrdef d on d.adrelid=c.oid and d.adnum=a.attnum
        """ + where + " order by 1,a.attnum").fetchall()
    writable = {}
    for name, column, generated, _, sequence in columns:
        if name in EXCLUDED:
            continue
        require(sequence is None, "Unexpected sequence in a transferred table.")
        if not generated:
            writable.setdefault(name, []).append(column)
    keys = dict(db.execute("""
        select n.nspname||'.'||c.relname,array_agg(a.attname::text order by k.pos)
        """ + base + """
        join pg_index i on i.indrelid=c.oid and i.indisprimary
        cross join lateral unnest(i.indkey) with ordinality k(num,pos)
        join pg_attribute a on a.attrelid=c.oid and a.attnum=k.num
        """ + where + " group by 1").fetchall())
    require(set(writable) <= set(keys), "A transferred table lacks a primary key.")
    constraints = db.execute("""
        select n.nspname||'.'||c.relname,x.conname,pg_get_constraintdef(x.oid),x.convalidated
        """ + base + " join pg_constraint x on x.conrelid=c.oid " + where + " order by 1,2").fetchall()
    indexes = db.execute("""
        select n.nspname||'.'||c.relname,pg_get_indexdef(i.indexrelid),i.indisvalid
        """ + base + " join pg_index i on i.indrelid=c.oid " + where + " order by 1,2").fetchall()
    triggers = db.execute("""
        select n.nspname||'.'||c.relname,t.tgname::text,t.tgenabled::text,pg_get_triggerdef(t.oid),
               pg_get_functiondef(t.tgfoid)
        """ + base + " join pg_trigger t on t.tgrelid=c.oid and not t.tgisinternal " +
        where + " order by 1,2").fetchall()
    require(all(row[-1] for row in constraints + indexes), "Invalid constraints or indexes.")
    require(all(row[2] == "O" for row in triggers), "Nonstandard trigger state.")
    edges = db.execute("""
        select n.nspname||'.'||c.relname,np.nspname||'.'||p.relname
        """ + base + """
        join pg_constraint x on x.conrelid=c.oid and x.contype='f'
        join pg_class p on p.oid=x.confrelid join pg_namespace np on np.oid=p.relnamespace
        """ + where + " order by 1,2").fetchall()
    deps = {name: set() for name in writable}
    for child, parent in edges:
        if child in deps:
            require(parent in deps, "Unexpected cross-schema or excluded parent table.")
            deps[child].add(parent)
    order = list(graphlib.TopologicalSorter(deps).static_order())
    return writable, keys, order, (columns, constraints, indexes, triggers)


@dataclass
class Record:
    data: dict
    fields: list


def read_rows(db, name, columns, keys, source):
    expression = sql.SQL("to_jsonb(t)")
    params = ()
    if name == "auth.users":
        # Clear transient credentials in PostgreSQL before transferring any bytes.
        expression = sql.SQL("to_jsonb(t) || %s::jsonb")
        params = (json.dumps(TOKEN_RESET),)
    if source and name == "public.catalog":
        for field in ("image_url", "media_url"):
            column = sql.Identifier("t", field)
            expression = sql.SQL("""{} || jsonb_build_object({},case when starts_with({}, %s)
                then %s || substr({}, %s) else {} end)""").format(
                expression, sql.Literal(field), column, column, column)
            params += (SOURCE_MEDIA, TARGET_MEDIA, len(SOURCE_MEDIA) + 1)
    fields = sql.SQL(",").join(sql.SQL("{}::text").format(sql.Identifier("r", c)) for c in columns)
    query = sql.SQL("""select to_jsonb(r)::text, array[{fields}]
        from {table} t cross join lateral jsonb_populate_record(null::{table},{expression}) r""").format(
        fields=fields, table=qualified(name), expression=expression)
    size, rows = 0, {}
    with db.cursor(name="sese_transfer_rows") as cursor:
        cursor.execute(query, params)
        for raw, values in cursor:
            size += len(raw.encode("utf-8")) + sum(len(v.encode("utf-8")) for v in values if v)
            require(size <= MAX_SNAPSHOT_BYTES, "The snapshot exceeds the reviewed size limit.")
            data = json.loads(raw, parse_float=Decimal)
            key = tuple(data[col] for col in keys)
            require(key not in rows, "Duplicate source or destination key.")
            rows[key] = Record(data, values)
    return rows, size


def snapshot(db, cols, keys, order, source):
    result, total = {}, 0
    for name in order:
        result[name], size = read_rows(db, name, cols[name], keys[name], source)
        total += size
        require(total <= MAX_SNAPSHOT_BYTES, "The snapshot exceeds the reviewed size limit.")
    return result


def seed_identity(data):
    meta = data["raw_app_meta_data"] or {}
    for tag in ("sese_channel", "sese_editorial_desk"):
        if tag in meta:
            require(set(meta) == {tag} and not data["email"] and not data["encrypted_password"]
                    and (data["banned_until"] or "").startswith("9999-12-31"), "Invalid editorial identity.")
            return tag, meta[tag]
    return None


def seed_ids(data):
    result = {}
    for rec in data["auth.users"].values():
        label = seed_identity(rec.data)
        if label:
            require(label not in result, "Duplicate editorial identity.")
            result[label] = rec.data["id"]
    return result


def without(row, fields):
    return {k: v for k, v in row.items() if k not in fields}


def review_seeds(source, target):
    publishers, other_publishers = seed_ids(source), seed_ids(target)
    require(len(publishers) == 12 and set(other_publishers) <= set(publishers),
            "Unexpected editorial publisher inventory.")
    members = {old: publishers[label] for label, old in other_publishers.items()}
    desks = {identifier for (tag, _), identifier in publishers.items() if tag == "sese_editorial_desk"}
    generated = {old for old, new in members.items() if old != new}
    require(not any((old,) in source["auth.users"] for old in generated), "Editorial UUID collision.")
    source_comments = {r.data["editorial_key"]: r.data for r in source["public.comments"].values()
                       if r.data["editorial_key"]}
    require(len(source_comments) == 93, "Unexpected prepared discussion inventory.")
    old_comments = set()
    for table, rows in target.items():
        for key, rec in rows.items():
            row = rec.data.copy()
            wanted = source[table].get(key)
            if table == "auth.users" and key[0] in generated:
                wanted = source[table][(members[key[0]],)]
                ignore = {"id", "created_at", "updated_at"}
                valid = without(row, ignore) == without(wanted.data, ignore)
            elif table == "public.profiles" and key[0] in members:
                row["id"] = members[key[0]]
                wanted = source[table].get((row["id"],))
                valid = wanted is not None and row == wanted.data
            elif table == "public.comments" and row["editorial_key"]:
                expected = source_comments.get(row["editorial_key"])
                require(expected is not None, "Unexpected editorial comment.")
                if row["id"] != expected["id"]:
                    require(key not in source[table], "Editorial comment UUID collision.")
                    old_comments.add(row["id"])
                    # Independently generated seed rows used a random UUID tie
                    # break for desk assignment. Only those rows can differ.
                    ignore = {"id", "created_at", "author_id"}
                    valid = (members.get(row["author_id"]) in desks and expected["author_id"] in desks
                             and without(row, ignore) == without(expected, ignore))
                else:
                    row["author_id"] = members.get(row["author_id"], row["author_id"])
                    valid = row == expected
            elif table == "public.catalog":
                row["publisher_id"] = members.get(row["publisher_id"], row["publisher_id"])
                for column in ("image_url", "media_url"):
                    link = row[column]
                    if link and link.startswith(SOURCE_MEDIA):
                        row[column] = TARGET_MEDIA + link[len(SOURCE_MEDIA):]
                valid = wanted is not None and row == wanted.data
            else:
                valid = wanted is not None and row == wanted.data
            require(valid, f"Unexpected or conflicting destination row in {table}.")
    if generated or old_comments:
        require(all(not rows for name, rows in target.items() if name not in SEED_TABLES)
                and len(other_publishers) == len(target["auth.users"])
                and all(k[0] in members for k in target["public.profiles"])
                and all(r.data["editorial_key"] for r in target["public.comments"].values()),
                "Seed UUID reconciliation requires a destination containing only the verified seeds.")
    return generated, old_comments


def check_cleanup_refs(db, members, comments):
    allowed = {("public.profiles", "id"), ("public.comments", "author_id"),
               ("public.catalog", "publisher_id")}
    parents = {"auth.users": members, "public.profiles": members, "public.comments": comments}
    for parent, ids in parents.items():
        if not ids:
            continue
        fks = db.execute("""
            select n.nspname||'.'||c.relname, a.attname, b.attname, cardinality(x.conkey)
            from pg_constraint x join pg_class c on c.oid=x.conrelid
            join pg_namespace n on n.oid=c.relnamespace
            join pg_attribute a on a.attrelid=x.conrelid and a.attnum=x.conkey[1]
            join pg_attribute b on b.attrelid=x.confrelid and b.attnum=x.confkey[1]
            where x.contype='f' and x.confrelid=%s::regclass
        """, (parent,)).fetchall()
        for child, col, target_col, arity in fks:
            require(arity == 1 and target_col == "id", "Unexpected incoming seed reference.")
            if (child, col) in allowed:
                continue
            count = db.execute(sql.SQL("select count(*) from {} where {}=any(%s::uuid[])")
                               .format(qualified(child), sql.Identifier(col)), (sorted(ids),)).fetchone()[0]
            require(not count, "A generated seed has an external reference.")


def remove_redundant_seeds(db, members, comments):
    # Catalog and both publisher references have already been compared by
    # editorial identity. Restore source identifiers within the same transaction.
    if members:
        db.execute("update public.catalog set publisher_id=null where publisher_id=any(%s::uuid[])",
                   (sorted(members),))
    for table, ids in (("public.comments", comments), ("public.profiles", members), ("auth.users", members)):
        if ids:
            result = db.execute(sql.SQL("delete from {} where id=any(%s::uuid[])").format(qualified(table)),
                                (sorted(ids),))
            require(result.rowcount == len(ids), "Unexpected seed reconciliation count.")


def set_replay_triggers(db, enabled):
    action = sql.SQL("enable") if enabled else sql.SQL("disable")
    for table, names in REPLAY_TRIGGERS.items():
        for trigger in names:
            db.execute(sql.SQL("alter table {} {} trigger {}").format(
                qualified(table), action, sql.Identifier(trigger)))


def import_rows(db, table, columns, keys, source):
    # Parent inserts may create device_alias_owners. Compare them before COPY.
    existing, _ = read_rows(db, table, columns, keys, False)
    require(existing.keys() <= source.keys(), f"Unexpected destination keys in {table}.")
    updates = [(key, rec) for key, rec in source.items()
               if key in existing and rec.data != existing[key].data]
    for key, rec in updates:
        # Only reviewed, publicly credited seed data may need an update. All
        # private data, including Auth password verifiers, travels as COPY data.
        public_seed = (table == "public.catalog" or
                       (table == "public.comments" and rec.data["editorial_key"]) or
                       (table == "auth.users" and seed_identity(rec.data)))
        require(bool(public_seed), f"Unexpected destination changes in {table}.")
        changed = [col for col in columns if col not in keys and rec.data[col] != existing[key].data[col]]
        if table == "auth.users":
            require(set(changed) <= {"created_at", "updated_at"}, "Unexpected editorial identity change.")
        if not changed:
            continue
        fields = sql.SQL(",").join(sql.SQL("{c}=v.{c}").format(c=sql.Identifier(c)) for c in changed)
        match = sql.SQL(" and ").join(sql.SQL("t.{c}=v.{c}").format(c=sql.Identifier(c)) for c in keys)
        payload = {col: rec.data[col] for col in [*keys, *changed]}
        update = sql.SQL("""update {tbl} t set {fields}
            from jsonb_populate_record(null::{tbl},%s::jsonb) v where {match}""").format(
            tbl=qualified(table), fields=fields, match=match)
        result = db.execute(update, (json.dumps(payload),))
        require(result.rowcount == 1, "Unexpected seed update count.")
    missing = [rec for key, rec in source.items() if key not in existing]
    if missing:
        statement = sql.SQL("copy {} ({}) from stdin").format(
            qualified(table), sql.SQL(",").join(map(sql.Identifier, columns)))
        with db.cursor() as cursor, cursor.copy(statement) as copy:
            for rec in missing:
                # Using PostgreSQL's text output preserves JSONB numbers, bytea
                # and dates exactly. The driver handles COPY escaping and nulls.
                copy.write_row(rec.fields)


def confirm_snapshot(source, destination):
    for table, wanted in source.items():
        actual = destination[table]
        require(wanted.keys() == actual.keys(), f"Key verification failed in {table}.")
        require(all(original.data == actual[key].data for key, original in wanted.items()),
                f"Value verification failed in {table}.")


def prepare(db, target):
    if target:
        db.execute("set transaction isolation level serializable, read write")
    else:
        db.execute("set transaction isolation level repeatable read, read only")
    db.execute("set local search_path=pg_catalog")
    db.execute("set local timezone='UTC'")
    db.execute("set local bytea_output='hex'")
    db.execute("set local row_security=off")
    db.execute("set local lock_timeout='10s'")
    db.execute("set local datestyle='ISO, YMD'")
    db.execute("set local client_min_messages=error")
    db.execute("set local log_parameter_max_length_on_error=0")


def transfer(source, target, apply):
    prepare(source, False)
    prepare(target, True)
    cols, keys, order, signature = schema(source)
    relations = sql.SQL(",").join(qualified(name) for name in sorted(cols))
    target.execute(sql.SQL("lock table {} in share row exclusive mode nowait").format(relations))
    tc, tk, to, ts = schema(target)
    require((cols, keys, order, signature) == (tc, tk, to, ts),
            "Table definitions, constraints, indexes or triggers differ.")
    check_auth_state(source, False)
    check_auth_state(target, True)
    for db in (source, target):
        active = db.execute("""
            select exists(select from private.password_link_leases where expires_at>now())
        """).fetchone()[0]
        require(not active, "A legacy link is still in progress.")
    original = snapshot(source, cols, keys, order, True)
    previous = snapshot(target, cols, keys, order, False)
    members, comments = review_seeds(original, previous)
    for rec in previous["public.comments"].values():
        if rec.data["author_id"] in members:
            require(bool(rec.data["editorial_key"]), "A noneditorial comment references a generated seed.")
            comments.add(rec.data["id"])
    check_cleanup_refs(target, members, comments)
    for name in sorted(cols):
        print(f"{name}: source {len(original[name])}, destination {len(previous[name])}")
    print(f"Verified redundant generated publisher IDs: {len(members)}. Comment IDs: {len(comments)}.")
    if not apply:
        return
    remove_redundant_seeds(target, members, comments)
    set_replay_triggers(target, False)
    for name in order:
        import_rows(target, name, cols[name], keys[name], original[name])
    set_replay_triggers(target, True)
    reset_destination_tokens(target)
    confirm_snapshot(original, snapshot(target, cols, keys, order, False))
    check_auth_state(target, True)
    confirm_destination_tokens(target)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-file", required=True, type=Path)
    parser.add_argument("--target-file", required=True, type=Path)
    parser.add_argument("--ca-file", type=Path, help="Official Supabase root certificate for both TLS connections.")
    parser.add_argument("--apply", action="store_true", help="Commit the verified destination snapshot.")
    args = parser.parse_args()
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    logging.disable(logging.CRITICAL)
    # Connection files and the pinned TLS host are the only connection inputs.
    for name in tuple(os.environ):
        if name.startswith("PG"):
            del os.environ[name]
    sc = config(args.source_file, SOURCE)
    tc = config(args.target_file, TARGET)
    if args.ca_file:
        ca_file = str(args.ca_file.resolve(strict=True))
        sc["sslrootcert"] = tc["sslrootcert"] = ca_file
    require(sc["host"] != tc["host"] or sc["user"] != tc["user"], "Connections must differ.")
    with psycopg.connect(**sc) as source, psycopg.connect(**tc) as target:
        transfer(source, target, args.apply)
        if not args.apply:
            target.rollback()
    print("Verified destination committed." if args.apply else "Preflight completed. No data copied.")


if __name__ == "__main__":
    try:
        main()
    except Stop as problem:
        print(str(problem), file=sys.stderr)
        sys.exit(2)
    except psycopg.Error as problem:
        print(f"Database operation failed ({problem.sqlstate or 'connection error'}). "
              "Check endpoint status and destination counts before retrying.", file=sys.stderr)
        sys.exit(3)
    except (Exception, KeyboardInterrupt) as problem:
        print(f"Transfer stopped ({type(problem).__name__}).", file=sys.stderr)
        sys.exit(4)
