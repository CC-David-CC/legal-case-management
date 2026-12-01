BEGIN;
CREATE SCHEMA webos_legal;

CREATE FUNCTION webos_legal.collections() RETURNS text[]
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
    SELECT ARRAY['matters','contacts','activities','tasks','events','bills','payments','transactions',
        'accounts','communications','notes','documents','users','taskLists','templates']
$$;

CREATE TABLE webos_legal.case_edition (
    subject text, item uuid, since bigint, until bigint, document_key text, offices_present boolean NOT NULL,
    PRIMARY KEY(subject,item,since),
    FOREIGN KEY(subject,item,since) REFERENCES webos_files.revision(subject,id,ordinal) DEFERRABLE INITIALLY DEFERRED,
    FOREIGN KEY(subject,item,until) REFERENCES webos_files.revision(subject,id,ordinal) DEFERRABLE INITIALLY DEFERRED,
    CHECK(until>since),
    CHECK(document_key ~ '^[A-Za-z0-9_-]{1,128}$')
);
CREATE UNIQUE INDEX legal_current_case ON webos_legal.case_edition(subject,item) WHERE until IS NULL;

CREATE TABLE webos_legal.office_key (
    subject text, item uuid, office text CHECK(office ~ '^[A-Za-z0-9_-]{0,64}$'),
    PRIMARY KEY(subject,item,office),
    FOREIGN KEY(subject,item) REFERENCES webos_files.item
);

CREATE TABLE webos_legal.record_key (
    subject text, item uuid, office text, native_key text,
    PRIMARY KEY(subject,item,office,native_key),
    FOREIGN KEY(subject,item,office) REFERENCES webos_legal.office_key,
    CHECK(native_key IN ('@profile','@backup','@settings','@timer')
        OR (split_part(native_key,':',1)=ANY(webos_legal.collections()) AND native_key ~ '^[A-Za-z]+:[A-Za-z0-9_-]{1,64}$')
        OR native_key ~ '^bill-lines:[A-Za-z0-9_-]{1,64}:[A-Za-z0-9_-]{1,64}$')
);

CREATE TABLE webos_legal.record_order (
    subject text, item uuid, office text, native_key text, since bigint, until bigint,
    slot integer NOT NULL CHECK(slot>=0),
    PRIMARY KEY(subject,item,office,native_key,since),
    FOREIGN KEY(subject,item,office,native_key) REFERENCES webos_legal.record_key,
    FOREIGN KEY(subject,item,since) REFERENCES webos_files.revision(subject,id,ordinal) DEFERRABLE INITIALLY DEFERRED,
    FOREIGN KEY(subject,item,until) REFERENCES webos_files.revision(subject,id,ordinal) DEFERRABLE INITIALLY DEFERRED,
    CHECK(until>since)
);
CREATE UNIQUE INDEX legal_current_order ON webos_legal.record_order(subject,item,office,native_key) WHERE until IS NULL;

CREATE TABLE webos_legal.field_fact (
    subject text, item uuid, office text, native_key text, path text[]
        CHECK(cardinality(path)<=24 AND octet_length(path::text)<=1050),
    since bigint, until bigint,
    kind text NOT NULL CHECK(kind IN ('object','array','scalar','link','money','allocation')),
    value jsonb, cents bigint,
    PRIMARY KEY(subject,item,office,native_key,path,since),
    FOREIGN KEY(subject,item,office,native_key) REFERENCES webos_legal.record_key,
    FOREIGN KEY(subject,item,since) REFERENCES webos_files.revision(subject,id,ordinal) DEFERRABLE INITIALLY DEFERRED,
    FOREIGN KEY(subject,item,until) REFERENCES webos_files.revision(subject,id,ordinal) DEFERRABLE INITIALLY DEFERRED,
    CHECK(until>since),
    CHECK(CASE WHEN kind='scalar' THEN value IS NOT NULL AND jsonb_typeof(value) IN ('null','number','boolean','string')
        ELSE value IS NULL END),
    CHECK(CASE WHEN kind='money' THEN cents IS NOT NULL AND cents BETWEEN -9007199254740991 AND 9007199254740991
        ELSE cents IS NULL END)
);
CREATE UNIQUE INDEX legal_current_field ON webos_legal.field_fact(subject,item,office,native_key,path) WHERE until IS NULL;

CREATE TABLE webos_legal.record_link (
    subject text, item uuid, office text, native_key text, path text[], since bigint, until bigint,
    target text NOT NULL,
    PRIMARY KEY(subject,item,office,native_key,path,since),
    FOREIGN KEY(subject,item,office,native_key) REFERENCES webos_legal.record_key,
    FOREIGN KEY(subject,item,office,target) REFERENCES webos_legal.record_key,
    FOREIGN KEY(subject,item,since) REFERENCES webos_files.revision(subject,id,ordinal) DEFERRABLE INITIALLY DEFERRED,
    FOREIGN KEY(subject,item,until) REFERENCES webos_files.revision(subject,id,ordinal) DEFERRABLE INITIALLY DEFERRED,
    CHECK(until>since)
);
CREATE UNIQUE INDEX legal_current_link ON webos_legal.record_link(subject,item,office,native_key,path) WHERE until IS NULL;

CREATE TABLE webos_legal.attachment_path (
    subject text, item uuid, office text, path text CHECK(octet_length(path)<=360), since bigint, until bigint,
    digest text NOT NULL REFERENCES webos_files.content,
    PRIMARY KEY(subject,item,office,path,since),
    FOREIGN KEY(subject,item,office) REFERENCES webos_legal.office_key,
    FOREIGN KEY(subject,item,since) REFERENCES webos_files.revision(subject,id,ordinal) DEFERRABLE INITIALLY DEFERRED,
    FOREIGN KEY(subject,item,until) REFERENCES webos_files.revision(subject,id,ordinal) DEFERRABLE INITIALLY DEFERRED,
    CHECK(until>since)
);
CREATE UNIQUE INDEX legal_current_path ON webos_legal.attachment_path(subject,item,office,path) WHERE until IS NULL;

ALTER TABLE webos_legal.case_edition ENABLE ROW LEVEL SECURITY;
ALTER TABLE webos_legal.office_key ENABLE ROW LEVEL SECURITY;
ALTER TABLE webos_legal.record_key ENABLE ROW LEVEL SECURITY;
ALTER TABLE webos_legal.record_order ENABLE ROW LEVEL SECURITY;
ALTER TABLE webos_legal.field_fact ENABLE ROW LEVEL SECURITY;
ALTER TABLE webos_legal.record_link ENABLE ROW LEVEL SECURITY;
ALTER TABLE webos_legal.attachment_path ENABLE ROW LEVEL SECURITY;

-- Split the office envelope before examining its independent collections.
CREATE FUNCTION webos_legal.office_documents(doc jsonb)
RETURNS TABLE(scope text, slot integer, profile jsonb, book jsonb)
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
    SELECT '',0,coalesce(doc->'office','null'),doc-ARRAY['app','version','projectId','office','offices']
    UNION ALL SELECT e#>>'{office,id}',n::integer,e->'office',e->'document'
        FROM jsonb_array_elements(coalesce(doc->'offices','[]')) WITH ORDINALITY offices(e,n)
$$;

CREATE FUNCTION webos_legal.office_records(book jsonb,profile jsonb,office_slot integer)
RETURNS TABLE(native_key text,slot integer,body jsonb)
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
    SELECT '@profile',office_slot,profile
    UNION ALL SELECT '@backup',0,(book->'backup')-ARRAY['settings','collections','app','version']
    UNION ALL SELECT '@settings',0,book#>'{backup,settings}'
    UNION ALL SELECT '@timer',0,book->'timer' WHERE book ? 'timer'
    UNION ALL
    SELECT c.name||':'||(r->>'id'),n::integer,CASE WHEN c.name='bills' THEN r-ARRAY['id','lines'] ELSE r-'id' END
    FROM jsonb_each(book#>'{backup,collections}') c(name,items)
    CROSS JOIN LATERAL jsonb_array_elements(c.items) WITH ORDINALITY records(r,n)
    UNION ALL
    SELECT 'bill-lines:'||(b->>'id')||':'||(l->>'id'),n::integer,l-'id'
    FROM jsonb_array_elements(book#>'{backup,collections,bills}') b
    CROSS JOIN LATERAL jsonb_array_elements(b->'lines') WITH ORDINALITY lines(l,n)
$$;

-- Current relational links. A detached issued line retains its archived source
-- identifier as a scalar fact; it cannot allocate current work a second time.
CREATE FUNCTION webos_legal.links(book jsonb)
RETURNS TABLE(native_key text,path text[],target text)
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
    WITH members AS MATERIALIZED (SELECT * FROM webos_legal.office_records(book,'null',0))
    SELECT m.native_key,ARRAY[p.field],p.target||':'||(m.body->>p.field)
    FROM members m JOIN (
        VALUES ('matters','clientId','contacts'),
            ('activities','matterId','matters'),('activities','billId','bills'),
            ('documents','matterId','matters'),('bills','matterId','matters'),('bills','clientId','contacts'),
            ('payments','matterId','matters'),('payments','billId','bills'),('payments','accountId','accounts'),
            ('transactions','matterId','matters'),('transactions','accountId','accounts'),
            ('transactions','paymentId','payments'),('transactions','billId','bills'),
            ('tasks','matterId','matters'),('events','matterId','matters'),('notes','matterId','matters'),
            ('communications','matterId','matters'),('@timer','matterId','matters')
    ) p(kind,field,target) ON p.kind=split_part(m.native_key,':',1)
    WHERE coalesce(m.body->>p.field,'')<>''
    UNION ALL
    SELECT m.native_key,ARRAY['related',(n-1)::text,'contactId'],'contacts:'||(entry->>'contactId')
    FROM members m CROSS JOIN LATERAL jsonb_array_elements(m.body->'related') WITH ORDINALITY r(entry,n)
    WHERE starts_with(m.native_key,'matters:') AND EXISTS(SELECT FROM members contact
        WHERE contact.native_key='contacts:'||(entry->>'contactId'))
    UNION ALL
    SELECT line.native_key,ARRAY['activityId'],source.native_key
    FROM members line JOIN members source ON source.native_key='activities:'||(line.body->>'activityId')
    JOIN members bill ON bill.native_key='bills:'||split_part(line.native_key,':',2)
    WHERE starts_with(line.native_key,'bill-lines:') AND bill.body->>'status'<>'void'
$$;

CREATE FUNCTION webos_legal.flatten(datum jsonb)
RETURNS TABLE(path text[],kind text,value jsonb) LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
    WITH RECURSIVE tree(path,data) AS (
        SELECT ARRAY[]::text[],datum
        UNION ALL
        SELECT t.path||c.key,c.value FROM tree t
        CROSS JOIN LATERAL (
            SELECT * FROM jsonb_each(CASE WHEN jsonb_typeof(t.data)='object' THEN t.data ELSE '{}' END)
            UNION ALL SELECT (n-1)::text,v FROM jsonb_array_elements(
                CASE WHEN jsonb_typeof(t.data)='array' THEN t.data ELSE '[]' END) WITH ORDINALITY e(v,n)
        ) c
    )
    SELECT t.path,CASE WHEN jsonb_typeof(t.data) IN ('array','object') THEN jsonb_typeof(t.data) ELSE 'scalar' END,
        CASE WHEN jsonb_typeof(t.data) NOT IN ('array','object') THEN t.data END
    FROM tree t
$$;

CREATE FUNCTION webos_legal.rebuild(nodes jsonb,max_depth integer) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE depth integer; layer jsonb:='{}';
BEGIN
    FOR depth IN REVERSE max_depth..0 LOOP
        WITH entries AS MATERIALIZED (SELECT * FROM jsonb_to_recordset(nodes) f(path text[],kind text,value jsonb)),
        child AS (
            SELECT f.path[1:depth] AS parent, f.path[depth+1] AS name, layer->f.path::text AS datum
            FROM entries f WHERE cardinality(f.path)=depth+1
        ), grouped AS (
            SELECT child.parent,
                jsonb_object_agg(child.name,child.datum) AS object_members,
                jsonb_agg(child.datum ORDER BY length(child.name),child.name COLLATE "C") AS array_members
            FROM child GROUP BY child.parent
        )
        SELECT coalesce(jsonb_object_agg(f.path::text,
            CASE f.kind
                WHEN 'scalar' THEN f.value
                WHEN 'object' THEN coalesce(g.object_members,'{}')
                WHEN 'array' THEN coalesce(g.array_members,'[]')
            END),'{}') INTO layer FROM entries f LEFT JOIN grouped g ON f.path=g.parent
        WHERE cardinality(f.path)=depth;
    END LOOP;
    RETURN layer->'{}';
END;
$$;

CREATE FUNCTION webos_legal.cents_position(key text, path text[], body jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
    SELECT (cardinality(path)=1 AND path[1]=ANY(ARRAY['amountCents','rateCents','priceCents','openingBalanceCents','trustMinimumCents']))
        OR (starts_with(key,'matters:') AND path[1]='billing' AND cardinality(path)=2
            AND path[2]=ANY(ARRAY['rateCents','flatFeeCents','budgetCents']))
        OR (key='@settings' AND path=ARRAY['billing','defaultRateCents'])
        OR (starts_with(key,'bills:') AND path=ARRAY['discount','value'] AND body#>>'{discount,type}'='amount')
$$;

CREATE FUNCTION webos_legal.check_book(book jsonb)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE c text; backup jsonb:=book->'backup'; collections jsonb:=backup->'collections';
    timer jsonb:=book->'timer'; members jsonb; bill jsonb; line jsonb; activity jsonb; allocated jsonb:='{}';
    item record; amount numeric; rate numeric; minutes numeric; step integer;
BEGIN
    IF jsonb_typeof(book) IS DISTINCT FROM 'object' OR book-ARRAY['backup','files','timer']<>'{}'
        OR backup->>'app' IS DISTINCT FROM 'legal' OR backup->'version' IS DISTINCT FROM '1'::jsonb
        OR backup-ARRAY['app','version','settings','collections','exportedAt','note']<>'{}'
        OR jsonb_typeof(backup->'settings') IS DISTINCT FROM 'object'
        OR jsonb_typeof(backup#>'{settings,currency}') IS DISTINCT FROM 'string'
        OR backup#>>'{settings,currency}' !~ '^[A-Z]{3}$'
        OR jsonb_typeof(collections) IS DISTINCT FROM 'object'
        OR collections-webos_legal.collections()<>'{}'
        OR jsonb_typeof(book->'files') IS DISTINCT FROM 'object' THEN
        RAISE EXCEPTION 'Invalid legal case book';
    END IF;
    step:=CASE WHEN backup#>>'{settings,currency}'='JPY' THEN 100 ELSE 1 END;
    FOREACH c IN ARRAY webos_legal.collections() LOOP
        IF jsonb_typeof(collections->c) IS DISTINCT FROM 'array'
            OR EXISTS(SELECT FROM jsonb_array_elements(collections->c) r
                WHERE jsonb_typeof(r) IS DISTINCT FROM 'object' OR jsonb_typeof(r->'id') IS DISTINCT FROM 'string'
                   OR r->>'id' !~ '^[A-Za-z0-9_-]{1,64}$')
            OR EXISTS(SELECT FROM jsonb_array_elements(collections->c) r GROUP BY r->>'id' HAVING count(*)>1) THEN
            RAISE EXCEPTION 'Invalid or duplicate identifier in %',c;
        END IF;
    END LOOP;
    IF EXISTS(SELECT FROM jsonb_array_elements(collections->'users') u WHERE u ? 'webosSubject'
            AND (jsonb_typeof(u->'webosSubject') IS DISTINCT FROM 'string'
                OR u->>'webosSubject' !~ '^user:[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'))
        OR EXISTS(SELECT FROM jsonb_array_elements(collections->'users') u WHERE u ? 'webosSubject'
            GROUP BY u->>'webosSubject' HAVING count(*)>1) THEN
        RAISE EXCEPTION 'Invalid or duplicate WebOS editor identity';
    END IF;
    IF EXISTS(SELECT FROM jsonb_array_elements(collections->'matters') m
        WHERE m->>'status' IS NULL OR m->>'status' NOT IN ('open','pending','closed')
            OR jsonb_typeof(m->'description') IS DISTINCT FROM 'string'
            OR (m ? 'related' AND jsonb_typeof(m->'related') IS DISTINCT FROM 'array')) THEN
        RAISE EXCEPTION 'Invalid matter';
    END IF;
    IF timer IS NOT NULL AND timer<>'null' AND (jsonb_typeof(timer) IS DISTINCT FROM 'object'
        OR timer-ARRAY['running','startedAt','accumulated','matterId','description','categoryId']<>'{}'
        OR jsonb_typeof(timer->'running') IS DISTINCT FROM 'boolean'
        OR EXISTS(SELECT FROM unnest(ARRAY['matterId','description','categoryId']) f
            WHERE jsonb_typeof(timer->f) IS DISTINCT FROM 'string')
        OR EXISTS(SELECT FROM unnest(ARRAY['startedAt','accumulated']) f WHERE jsonb_typeof(timer->f) IS DISTINCT FROM 'number'
            OR (timer->>f)::numeric NOT BETWEEN 0 AND 9007199254740991
            OR trunc((timer->>f)::numeric)<>(timer->>f)::numeric)) THEN
        RAISE EXCEPTION 'Invalid office timer';
    END IF;
    SELECT coalesce(jsonb_object_agg(a->>'id',a),'{}') INTO members FROM jsonb_array_elements(collections->'activities') a;
    FOR bill IN SELECT * FROM jsonb_array_elements(collections->'bills') LOOP
        IF jsonb_typeof(bill->'matterId') IS DISTINCT FROM 'string' OR bill->>'matterId'=''
            OR bill->>'status' IS NULL OR bill->>'status' NOT IN ('draft','pending','issued','void')
            OR jsonb_typeof(bill->'lines') IS DISTINCT FROM 'array'
            OR EXISTS(SELECT FROM jsonb_array_elements(bill->'lines') l
                WHERE jsonb_typeof(l) IS DISTINCT FROM 'object' OR jsonb_typeof(l->'id') IS DISTINCT FROM 'string'
                   OR l->>'id' !~ '^[A-Za-z0-9_-]{1,64}$')
            OR EXISTS(SELECT FROM jsonb_array_elements(bill->'lines') l GROUP BY l->>'id' HAVING count(*)>1) THEN
            RAISE EXCEPTION 'Invalid bill or duplicate line';
        END IF;
        FOR line IN SELECT * FROM jsonb_array_elements(bill->'lines') LOOP
            IF jsonb_typeof(line->'amountCents') IS DISTINCT FROM 'number' THEN
                RAISE EXCEPTION 'Bill line requires integer cents';
            END IF;
            IF line->>'kind'='time' THEN
                IF jsonb_typeof(line->'minutes') IS DISTINCT FROM 'number'
                    OR jsonb_typeof(line->'rateCents') IS DISTINCT FROM 'number' THEN
                    RAISE EXCEPTION 'Time line requires minutes and a rate';
                END IF;
                minutes:=(line->>'minutes')::numeric;
                rate:=(line->>'rateCents')::numeric;
                amount:=(line->>'amountCents')::numeric;
                IF minutes<>trunc(minutes) OR minutes NOT BETWEEN 0 AND 44640 OR rate<0
                    OR amount<>round(minutes*rate/(60*step))*step THEN
                    RAISE EXCEPTION 'Time line differs from its exact minutes and rate';
                END IF;
            END IF;
            IF coalesce(line->>'activityId','')='' OR bill->>'status'='void' THEN CONTINUE; END IF;
            IF jsonb_typeof(line->'activityId') IS DISTINCT FROM 'string' THEN
                RAISE EXCEPTION 'Invalid bill line source';
            END IF;
            activity:=members->(line->>'activityId');
            IF activity IS NULL AND bill->>'status'='issued' THEN CONTINUE; END IF;
            IF activity IS NULL OR activity->>'matterId' IS DISTINCT FROM bill->>'matterId'
                OR allocated ? (line->>'activityId') THEN
                RAISE EXCEPTION 'Bill line repeats, misattributes, or loses the current work entry';
            END IF;
            allocated:=jsonb_set(allocated,ARRAY[line->>'activityId'],to_jsonb(bill->>'id'));
        END LOOP;
    END LOOP;
    IF EXISTS(SELECT FROM jsonb_each(members) a WHERE nullif(a.value->>'billId','') IS DISTINCT FROM allocated->>a.key) THEN
        RAISE EXCEPTION 'Activity and current bill allocation differ';
    END IF;
    IF EXISTS(
        WITH bills AS (SELECT value AS body FROM jsonb_array_elements(collections->'bills'))
        SELECT FROM jsonb_array_elements(collections->'payments') pay
        LEFT JOIN bills b ON b.body->>'id'=pay->>'billId'
        WHERE coalesce(pay->>'billId','')<>'' AND (b.body->>'status' IS DISTINCT FROM 'issued'
            OR pay->>'matterId' IS DISTINCT FROM b.body->>'matterId')
    ) THEN
        RAISE EXCEPTION 'A payment must refer to its issued bill and the same matter';
    END IF;
    SELECT jsonb_object_agg(r.native_key,true) INTO members FROM webos_legal.office_records(book,'null',0) r;
    FOR item IN SELECT l.*,r.body#>l.path AS raw
        FROM webos_legal.links(book) l
        JOIN webos_legal.office_records(book,'null',0) r USING(native_key)
    LOOP
        IF NOT (members ? item.target) OR jsonb_typeof(item.raw) IS DISTINCT FROM 'string' THEN
            RAISE EXCEPTION 'Legal reference % belongs in its own project and office',item.path;
        END IF;
    END LOOP;
END;
$$;

CREATE FUNCTION webos_legal.check_history(prior jsonb, next jsonb)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE bill jsonb; changed jsonb; metadata constant text[]:=ARRAY['updatedAt','sentAt','status','voidedAt'];
BEGIN
    FOR bill IN SELECT value FROM jsonb_array_elements(prior#>'{backup,collections,bills}') b
        WHERE b.value->>'status' IN ('issued','void')
    LOOP
        SELECT value INTO changed FROM jsonb_array_elements(next#>'{backup,collections,bills}')
            WHERE value->>'id'=bill->>'id';
        IF changed IS NULL OR changed-metadata IS DISTINCT FROM bill-metadata
            OR prior#>>'{backup,settings,currency}' IS DISTINCT FROM next#>>'{backup,settings,currency}'
            OR (bill->>'status'='void' AND changed->>'status' IS DISTINCT FROM 'void')
            OR (bill->>'status'='issued' AND changed->>'status' NOT IN ('issued','void'))
            OR (changed->>'status'='void' AND coalesce(changed->>'voidedAt','')='')
            OR (bill->>'status'='void' AND changed->'voidedAt' IS DISTINCT FROM bill->'voidedAt') THEN
            RAISE EXCEPTION 'An accepted issued or void bill keeps its original scope, currency and lines';
        END IF;
    END LOOP;
END;
$$;

CREATE FUNCTION webos_legal.apply_records(who text,file_id uuid,edition bigint,records jsonb,links jsonb)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE fields jsonb;
BEGIN
    INSERT INTO webos_legal.office_key
    SELECT DISTINCT who,file_id,m.office FROM jsonb_to_recordset(records) m(office text) ON CONFLICT DO NOTHING;
    INSERT INTO webos_legal.record_key
    SELECT who,file_id,m.office,m.native_key FROM jsonb_to_recordset(records) m(office text,native_key text) ON CONFLICT DO NOTHING;

    UPDATE webos_legal.record_order p SET until=edition
    WHERE (p.subject,p.item)=(who,file_id) AND p.until IS NULL AND NOT EXISTS(
        SELECT FROM jsonb_to_recordset(records) m(office text,native_key text,slot integer)
        WHERE (p.office,p.native_key,p.slot)=(m.office,m.native_key,m.slot));
    INSERT INTO webos_legal.record_order(subject,item,office,native_key,since,slot)
    SELECT who,file_id,m.office,m.native_key,edition,m.slot
    FROM jsonb_to_recordset(records) m(office text,native_key text,slot integer)
    WHERE NOT EXISTS(SELECT FROM webos_legal.record_order p
        WHERE (p.subject,p.item,p.office,p.native_key)=(who,file_id,m.office,m.native_key) AND p.until IS NULL);

    WITH nodes AS (
        SELECT m.office,m.native_key,f.path,f.value,
            CASE WHEN l.target IS NOT NULL AND starts_with(m.native_key,'activities:') AND f.path=ARRAY['billId'] THEN 'allocation'
                 WHEN l.target IS NOT NULL THEN 'link'
                 WHEN webos_legal.cents_position(m.native_key,f.path,m.body) AND (f.value IS NULL OR f.value<>'null') THEN 'money'
                 ELSE f.kind END AS kind
        FROM jsonb_to_recordset(records) m(office text,native_key text,body jsonb)
        CROSS JOIN LATERAL webos_legal.flatten(m.body) f
        LEFT JOIN jsonb_to_recordset(links) l(office text,native_key text,path text[],target text)
            ON (l.office,l.native_key,l.path)=(m.office,m.native_key,f.path)
    )
    SELECT jsonb_agg(jsonb_build_object('office',n.office,'native_key',n.native_key,'path',n.path,'kind',n.kind,
        'value',CASE WHEN n.kind='scalar' THEN n.value END,
        'cents',CASE WHEN n.kind='money' THEN n.value END)) INTO fields FROM nodes n;
    IF EXISTS(SELECT FROM jsonb_to_recordset(fields) f(kind text,cents jsonb)
        WHERE f.kind='money' AND (jsonb_typeof(f.cents) IS DISTINCT FROM 'number'
            OR (f.cents#>>'{}')::numeric<>trunc((f.cents#>>'{}')::numeric))) THEN
        RAISE EXCEPTION 'Legal money values require exact integer cents';
    END IF;

    UPDATE webos_legal.field_fact f SET until=edition
    WHERE (f.subject,f.item)=(who,file_id) AND f.until IS NULL AND NOT EXISTS(
        SELECT FROM jsonb_to_recordset(fields) n(office text,native_key text,path text[],kind text,value jsonb,cents numeric)
        WHERE (f.office,f.native_key,f.path,f.kind)=(n.office,n.native_key,n.path,n.kind)
            AND f.value IS NOT DISTINCT FROM CASE n.kind WHEN 'scalar' THEN coalesce(n.value,'null') END
            AND f.cents IS NOT DISTINCT FROM n.cents);
    INSERT INTO webos_legal.field_fact(subject,item,office,native_key,path,since,kind,value,cents)
    SELECT who,file_id,n.office,n.native_key,n.path,edition,n.kind,CASE n.kind WHEN 'scalar' THEN coalesce(n.value,'null') END,
        n.cents::bigint
    FROM jsonb_to_recordset(fields) n(office text,native_key text,path text[],kind text,value jsonb,cents numeric)
    WHERE NOT EXISTS(SELECT FROM webos_legal.field_fact f
        WHERE (f.subject,f.item,f.office,f.native_key,f.path)=(who,file_id,n.office,n.native_key,n.path) AND f.until IS NULL);

    UPDATE webos_legal.record_link r SET until=edition
    WHERE (r.subject,r.item)=(who,file_id) AND r.until IS NULL AND NOT EXISTS(
        SELECT FROM jsonb_to_recordset(links) l(office text,native_key text,path text[],target text)
        WHERE (r.office,r.native_key,r.path,r.target)=(l.office,l.native_key,l.path,l.target));
    INSERT INTO webos_legal.record_link(subject,item,office,native_key,path,since,target)
    SELECT who,file_id,l.office,l.native_key,l.path,edition,l.target
    FROM jsonb_to_recordset(links) l(office text,native_key text,path text[],target text)
    WHERE NOT (starts_with(l.native_key,'activities:') AND l.path=ARRAY['billId'])
        AND NOT EXISTS(SELECT FROM webos_legal.record_link r
        WHERE (r.subject,r.item,r.office,r.native_key,r.path)=(who,file_id,l.office,l.native_key,l.path) AND r.until IS NULL);
END;
$$;

CREATE FUNCTION webos_legal.apply_attachments(who text,file_id uuid,edition bigint,doc jsonb)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE entry record; raw bytea; checksum text; digests jsonb:='[]';
BEGIN
    IF EXISTS(SELECT FROM webos_legal.office_documents(doc) o
        CROSS JOIN LATERAL jsonb_array_elements(o.book#>'{backup,collections,documents}') d
        WHERE d->'file' IS NOT NULL AND d->'file'<>'null'
            AND (jsonb_typeof(d->'file') IS DISTINCT FROM 'object'
                OR jsonb_typeof(d#>'{file,path}') IS DISTINCT FROM 'string'
                OR jsonb_typeof(d#>'{file,size}') IS DISTINCT FROM 'number'
                OR jsonb_typeof(d#>'{file,name}') IS DISTINCT FROM 'string')) THEN
        RAISE EXCEPTION 'Invalid legal document metadata';
    END IF;
    FOR entry IN
        WITH offices AS MATERIALIZED (SELECT * FROM webos_legal.office_documents(doc)),
        manifests AS (
            SELECT o.scope,d#>>'{file,path}' AS path,d#>'{file,size}' AS size
            FROM offices o CROSS JOIN LATERAL jsonb_array_elements(o.book#>'{backup,collections,documents}') d
            WHERE d->'file' IS NOT NULL AND d->'file'<>'null'
        ), payloads AS (
            SELECT o.scope,f.key AS path,f.value AS encoded
            FROM offices o CROSS JOIN LATERAL jsonb_each(o.book->'files') f
        )
        SELECT coalesce(m.scope,b.scope) AS office,coalesce(m.path,b.path) AS path,
            b.encoded,m.size,count(*) OVER (PARTITION BY coalesce(m.scope,b.scope),coalesce(m.path,b.path)) AS copies
        FROM manifests m FULL JOIN payloads b USING(scope,path)
    LOOP
        IF entry.size IS NULL OR jsonb_typeof(entry.encoded) IS DISTINCT FROM 'string' OR entry.copies<>1
            OR entry.path !~ '^docs/[A-Za-z0-9._ -]+/[A-Za-z0-9._ -]+$'
            OR split_part(entry.path,'/',2) IN ('.','..') OR split_part(entry.path,'/',3) IN ('.','..') THEN
            RAISE EXCEPTION 'Missing, duplicate or unreferenced legal attachment';
        END IF;
        raw:=decode(entry.encoded#>>'{}','base64');
        IF octet_length(raw)>52428800 OR entry.size IS DISTINCT FROM to_jsonb(octet_length(raw))
            OR replace(encode(raw,'base64'),chr(10),'') IS DISTINCT FROM entry.encoded#>>'{}' THEN
            RAISE EXCEPTION 'Legal attachment size or encoding differs';
        END IF;
        checksum:=encode(sha256(raw),'hex');
        INSERT INTO webos_files.content(bytes) VALUES(raw) ON CONFLICT(digest) DO NOTHING;
        IF NOT EXISTS(SELECT FROM webos_files.content c WHERE c.digest=checksum AND c.bytes=raw) THEN
            RAISE EXCEPTION 'Legal attachment digest does not identify these bytes';
        END IF;
        digests:=digests||jsonb_build_array(jsonb_build_object('office',entry.office,'path',entry.path,'digest',checksum));
    END LOOP;
    UPDATE webos_legal.attachment_path p SET until=edition
    WHERE (p.subject,p.item)=(who,file_id) AND p.until IS NULL AND NOT EXISTS(
        SELECT FROM jsonb_to_recordset(digests) f(office text,path text,digest text)
        WHERE (p.office,p.path,p.digest)=(f.office,f.path,f.digest));
    INSERT INTO webos_legal.attachment_path(subject,item,office,path,since,digest)
    SELECT who,file_id,f.office,f.path,edition,f.digest FROM jsonb_to_recordset(digests) f(office text,path text,digest text)
    WHERE NOT EXISTS(SELECT FROM webos_legal.attachment_path p
        WHERE (p.subject,p.item,p.office,p.path)=(who,file_id,f.office,f.path) AND p.until IS NULL);
END;
$$;

CREATE FUNCTION webos_legal.read_native(who text,file_id uuid,edition bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog SET jit=off AS $$
DECLARE document_id text; office_list boolean; output jsonb; offices jsonb;
BEGIN
    SELECT e.document_key,e.offices_present INTO STRICT document_id,office_list FROM webos_legal.case_edition e WHERE (e.subject,e.item)=(who,file_id)
        AND e.since<=edition AND (e.until IS NULL OR e.until>edition);
    WITH edges AS MATERIALIZED (
        SELECT l.office,l.native_key,l.path,l.target FROM webos_legal.record_link l WHERE (l.subject,l.item)=(who,file_id)
            AND l.since<=edition AND (l.until IS NULL OR l.until>edition)
    ), allocations AS MATERIALIZED (
        SELECT e.office,e.target AS native_key,split_part(e.native_key,':',2) AS bill
        FROM edges e WHERE starts_with(e.native_key,'bill-lines:') AND e.path=ARRAY['activityId']
    ), facts AS MATERIALIZED (
        SELECT f.office,f.native_key,max(cardinality(f.path)) AS depth,
            jsonb_agg(jsonb_build_object('path',f.path,
                'kind',CASE WHEN f.kind IN ('link','money','allocation') THEN 'scalar' ELSE f.kind END,
                'value',CASE f.kind WHEN 'link' THEN to_jsonb(split_part(e.target,':',2))
                    WHEN 'money' THEN to_jsonb(f.cents) WHEN 'allocation' THEN to_jsonb(a.bill) ELSE f.value END)) AS nodes
        FROM webos_legal.field_fact f LEFT JOIN edges e USING(office,native_key,path)
        LEFT JOIN allocations a USING(office,native_key)
        WHERE (f.subject,f.item)=(who,file_id) AND f.since<=edition AND (f.until IS NULL OR f.until>edition)
        GROUP BY f.office,f.native_key
    ), ordered AS MATERIALIZED (
        SELECT f.office,f.native_key,split_part(f.native_key,':',1) AS collection,o.slot,
            webos_legal.rebuild(f.nodes,f.depth) AS fields
        FROM facts f JOIN webos_legal.record_order o USING(office,native_key)
        WHERE (o.subject,o.item)=(who,file_id) AND o.since<=edition AND (o.until IS NULL OR o.until>edition)
    ), detail AS MATERIALIZED (
        SELECT office,native_key,collection,slot,
            CASE WHEN collection='bill-lines' THEN fields||jsonb_build_object('id',split_part(native_key,':',3))
                 WHEN starts_with(collection,'@') THEN fields
                 ELSE fields||jsonb_build_object('id',split_part(native_key,':',2)) END AS body
        FROM ordered
    ), lines AS MATERIALIZED (
        SELECT d.office,'bills:'||split_part(d.native_key,':',2) AS bill,
            jsonb_agg(d.body ORDER BY d.slot) AS entries
        FROM detail d WHERE d.collection='bill-lines' GROUP BY 1,2
    ), lists AS MATERIALIZED (
        SELECT d.office,d.collection,jsonb_agg(CASE WHEN d.collection='bills'
                    THEN d.body||jsonb_build_object('lines',coalesce(l.entries,'[]'))
                    ELSE d.body END ORDER BY d.slot) AS entities
        FROM detail d LEFT JOIN lines l ON (d.office,d.native_key)=(l.office,l.bill)
        WHERE d.collection=ANY(webos_legal.collections()) GROUP BY 1,2
    ), headers AS MATERIALIZED (
        SELECT d.office,jsonb_object_agg(d.collection,d.body) AS header
        FROM detail d WHERE starts_with(d.collection,'@') GROUP BY d.office
    ), attachments AS MATERIALIZED (
        SELECT p.office,jsonb_object_agg(p.path,replace(encode(c.bytes,'base64'),chr(10),'')) AS originals
        FROM webos_legal.attachment_path p JOIN webos_files.content c USING(digest)
        WHERE (p.subject,p.item)=(who,file_id) AND p.since<=edition AND (p.until IS NULL OR p.until>edition)
        GROUP BY p.office
    ), rendered AS (
        SELECT o.office,o.slot,h.header->'@profile' AS profile,
            jsonb_build_object('backup',h.header->'@backup'||jsonb_build_object('app','legal','version',1,
                  'settings',h.header->'@settings','collections',(SELECT jsonb_object_agg(k,coalesce(l.entities,'[]'))
                    FROM unnest(webos_legal.collections()) k LEFT JOIN lists l ON (l.office,l.collection)=(o.office,k))),
                'files',coalesce(a.originals,'{}'))
            ||CASE WHEN h.header ? '@timer' THEN jsonb_build_object('timer',h.header->'@timer') ELSE '{}' END AS book
        FROM detail o JOIN headers h USING(office) LEFT JOIN attachments a USING(office)
        WHERE o.collection='@profile'
    )
    SELECT (SELECT r.book||CASE WHEN r.profile='null' THEN '{}' ELSE jsonb_build_object('office',r.profile) END
               FROM rendered r WHERE r.office=''),
           (SELECT jsonb_agg(jsonb_build_object('office',r.profile,'document',r.book) ORDER BY r.slot)
               FROM rendered r WHERE r.office<>'')
    INTO output,offices;
    RETURN output||jsonb_build_object('app','legal-case-management','version',1)
        ||CASE WHEN document_id IS NULL THEN '{}' ELSE jsonb_build_object('projectId',document_id) END
        ||CASE WHEN office_list THEN jsonb_build_object('offices',coalesce(offices,'[]')) ELSE '{}' END;
END;
$$;

CREATE FUNCTION webos_legal.write_native(who text,file_id uuid,edition bigint,doc jsonb)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog SET jit=off AS $$
DECLARE document_id text:=doc->>'projectId'; last webos_legal.case_edition; office_rec record; former record;
    historic jsonb; current_book jsonb; records jsonb; links jsonb;
BEGIN
    IF jsonb_typeof(doc) IS DISTINCT FROM 'object' OR doc->>'app' IS DISTINCT FROM 'legal-case-management'
        OR doc->'version' IS DISTINCT FROM '1'::jsonb
        OR doc-ARRAY['app','version','projectId','backup','files','timer','office','offices']<>'{}'
        OR (doc ? 'projectId' AND (jsonb_typeof(doc->'projectId') IS DISTINCT FROM 'string'
            OR document_id !~ '^[A-Za-z0-9_-]{1,128}$'))
        OR (doc ? 'offices' AND jsonb_typeof(doc->'offices') IS DISTINCT FROM 'array')
        OR (jsonb_array_length(doc->'offices')>0 AND NOT (doc ? 'office'))
        OR EXISTS(SELECT FROM jsonb_array_elements(doc->'offices') o
                  WHERE jsonb_typeof(o) IS DISTINCT FROM 'object' OR o-ARRAY['office','document']<>'{}'
                     OR jsonb_typeof(o->'office') IS DISTINCT FROM 'object') THEN
        RAISE EXCEPTION 'Invalid Legal Case Management project envelope';
    END IF;
    IF (doc ? 'office' AND jsonb_typeof(doc->'office') IS DISTINCT FROM 'object')
        OR EXISTS(SELECT FROM webos_legal.office_documents(doc) o WHERE o.profile<>'null'
            AND (o.profile-ARRAY['id','name','zone']<>'{}'
            OR jsonb_typeof(o.profile->'id') IS DISTINCT FROM 'string' OR o.profile->>'id' !~ '^[A-Za-z0-9_-]{1,64}$'
            OR jsonb_typeof(o.profile->'name') IS DISTINCT FROM 'string' OR length(btrim(o.profile->>'name')) NOT BETWEEN 1 AND 80
            OR btrim(o.profile->>'name') IS DISTINCT FROM o.profile->>'name'
            OR jsonb_typeof(o.profile->'zone') IS DISTINCT FROM 'string'
            OR NOT EXISTS(SELECT FROM pg_timezone_names z WHERE z.name=o.profile->>'zone')))
        OR EXISTS(SELECT FROM webos_legal.office_documents(doc) o WHERE o.profile<>'null' GROUP BY o.profile->>'id' HAVING count(*)>1)
        OR EXISTS(SELECT FROM webos_legal.office_documents(doc) o WHERE o.profile<>'null'
                    GROUP BY lower(o.profile->>'name') HAVING count(*)>1) THEN
        RAISE EXCEPTION 'Invalid or duplicate office profile';
    END IF;
    FOR office_rec IN SELECT * FROM webos_legal.office_documents(doc) LOOP
        PERFORM webos_legal.check_book(office_rec.book);
    END LOOP;
    SELECT * INTO last FROM webos_legal.case_edition e WHERE (e.subject,e.item)=(who,file_id) AND e.until IS NULL;
    IF last.document_key IS NOT NULL AND last.document_key IS DISTINCT FROM document_id THEN
        RAISE EXCEPTION 'The accepted project identifier cannot change';
    END IF;
    IF last.subject IS NOT NULL AND EXISTS(
        SELECT FROM webos_legal.field_fact f WHERE (f.subject,f.item)=(who,file_id) AND f.until IS NULL
            AND starts_with(f.native_key,'bills:') AND f.path=ARRAY['status'] AND f.value IN ('"issued"','"void"')) THEN
        historic:=webos_legal.read_native(who,file_id,edition-1);
        FOR former IN SELECT * FROM webos_legal.office_documents(historic) LOOP
            SELECT o.book INTO current_book FROM webos_legal.office_documents(doc) o WHERE o.scope=former.scope;
            PERFORM webos_legal.check_history(former.book,current_book);
        END LOOP;
    END IF;
    IF last.subject IS NULL OR last.document_key IS DISTINCT FROM document_id
        OR last.offices_present IS DISTINCT FROM (doc ? 'offices') THEN
        UPDATE webos_legal.case_edition e SET until=edition WHERE (e.subject,e.item)=(who,file_id) AND e.until IS NULL;
        INSERT INTO webos_legal.case_edition(subject,item,since,document_key,offices_present)
        VALUES(who,file_id,edition,document_id,doc ? 'offices');
    END IF;

    SELECT jsonb_agg(to_jsonb(r)||jsonb_build_object('office',o.scope)) INTO records
    FROM webos_legal.office_documents(doc) o
    CROSS JOIN LATERAL webos_legal.office_records(o.book,o.profile,o.slot) r;
    SELECT coalesce(jsonb_agg(to_jsonb(l)||jsonb_build_object('office',o.scope)),'[]') INTO links
    FROM webos_legal.office_documents(doc) o CROSS JOIN LATERAL webos_legal.links(o.book) l;
    PERFORM webos_legal.apply_records(who,file_id,edition,records,links);
    PERFORM webos_legal.apply_attachments(who,file_id,edition,doc);
EXCEPTION WHEN data_exception OR integrity_constraint_violation OR raise_exception THEN
    RAISE EXCEPTION 'Invalid Legal Case Management project (%).',SQLERRM USING ERRCODE='22023';
END;
$$;

CREATE VIEW webos_legal.native_editions AS
    SELECT r.subject AS owner_subject,r.id AS item,r.ordinal,e.document_key
    FROM webos_files.revision r JOIN webos_legal.case_edition e ON e.subject=r.subject AND e.item=r.id
        AND e.since<=r.ordinal AND (e.until IS NULL OR e.until>r.ordinal)
    WHERE r.codec='legal-case-management/1-json-1';

INSERT INTO webos_files.project_codec VALUES('legal-case-management/1-json-1','legal-case-management','webos_legal','write_native','read_native');
INSERT INTO webos_files.project_extension VALUES('.legalcase','legal-case-management/1-json-1');
INSERT INTO webos_teams.document_format VALUES('legal-case-management','.legalcase','webos_legal.native_editions'::regclass);
INSERT INTO webos_teams.command VALUES('legal-case-management','legal-case-management.read-project'),
    ('legal-case-management','legal-case-management.edit-project');
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA webos_legal FROM PUBLIC;
COMMIT;
