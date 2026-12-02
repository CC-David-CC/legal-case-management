BEGIN;

-- Pin financial changes using relational period boundaries. Team and
-- Exchange pin separately accepted case dispositions and original evidence.
CREATE VIEW webos_legal.receipt_editions AS
WITH issued AS NOT MATERIALIZED (
    SELECT subject,item,office,native_key,since,until FROM webos_legal.field_fact
    WHERE starts_with(native_key,'bills:') AND path=ARRAY['status'] AND value IN ('"issued"','"void"')
), money_periods AS NOT MATERIALIZED (
    SELECT subject,item,since,until FROM webos_legal.field_fact
    WHERE split_part(native_key,':',1) IN ('payments','transactions') AND path<>ARRAY['updatedAt']
    UNION ALL
    SELECT subject,item,since,until FROM webos_legal.record_link
    WHERE split_part(native_key,':',1) IN ('payments','transactions')
)
SELECT subject,item,since AS ordinal FROM issued
UNION
SELECT f.subject,f.item,b.ordinal
FROM webos_legal.field_fact f JOIN issued i USING(subject,item,office,native_key)
CROSS JOIN LATERAL unnest(ARRAY[f.since,f.until]) b(ordinal)
WHERE f.path=ARRAY['sentAt'] AND f.value IS DISTINCT FROM 'null'::jsonb
  AND i.since<=b.ordinal AND (i.until IS NULL OR i.until>=b.ordinal)
UNION
SELECT f.subject,f.item,b.ordinal FROM money_periods f
CROSS JOIN LATERAL unnest(ARRAY[f.since,f.until]) b(ordinal) WHERE b.ordinal IS NOT NULL;
REVOKE ALL ON webos_legal.receipt_editions FROM PUBLIC;

CREATE FUNCTION webos_legal.purge_unreferenced_editions(who text,file_id uuid,kept bigint[])
RETURNS TABLE(ordinals bigint[],attachments text[],pending boolean)
LANGUAGE plpgsql SET search_path=pg_catalog SET jit=off AS $$
DECLARE prior_digests text[];
BEGIN
    SELECT array_agg(r.ordinal ORDER BY r.ordinal) INTO ordinals FROM webos_files.revision r
    WHERE (r.subject,r.id)=(who,file_id) AND NOT r.ordinal=ANY(kept);
    pending:=false;
    IF ordinals IS NULL THEN RETURN NEXT; RETURN; END IF;

    SELECT array_agg(DISTINCT p.digest) INTO prior_digests FROM webos_legal.attachment_path p
    WHERE (p.subject,p.item)=(who,file_id);

    PERFORM webos_files.prune_temporal_periods('webos_legal.case_edition',who,file_id,kept);
    PERFORM webos_files.prune_temporal_periods('webos_legal.record_order',who,file_id,kept);
    PERFORM webos_files.prune_temporal_periods('webos_legal.field_fact',who,file_id,kept);
    PERFORM webos_files.prune_temporal_periods('webos_legal.record_link',who,file_id,kept);
    PERFORM webos_files.prune_temporal_periods('webos_legal.attachment_path',who,file_id,kept);

    DELETE FROM webos_legal.record_key k WHERE (k.subject,k.item)=(who,file_id)
      AND NOT EXISTS(SELECT FROM webos_legal.record_order o
          WHERE (o.subject,o.item,o.office,o.native_key)=(k.subject,k.item,k.office,k.native_key))
      AND NOT EXISTS(SELECT FROM webos_legal.field_fact f
          WHERE (f.subject,f.item,f.office,f.native_key)=(k.subject,k.item,k.office,k.native_key))
      AND NOT EXISTS(SELECT FROM webos_legal.record_link l
          WHERE (l.subject,l.item,l.office,l.native_key)=(k.subject,k.item,k.office,k.native_key))
      AND NOT EXISTS(SELECT FROM webos_legal.record_link l
          WHERE (l.subject,l.item,l.office,l.target)=(k.subject,k.item,k.office,k.native_key));
    DELETE FROM webos_legal.office_key k WHERE (k.subject,k.item)=(who,file_id)
      AND NOT EXISTS(SELECT FROM webos_legal.record_key r
          WHERE (r.subject,r.item,r.office)=(k.subject,k.item,k.office))
      AND NOT EXISTS(SELECT FROM webos_legal.attachment_path p
          WHERE (p.subject,p.item,p.office)=(k.subject,k.item,k.office));

    SELECT array_agg(digest) INTO attachments FROM unnest(prior_digests) AS b(digest)
    WHERE NOT EXISTS(SELECT FROM webos_legal.attachment_path p WHERE (p.subject,p.item,p.digest)=(who,file_id,b.digest));
    RETURN NEXT;
END;
$$;

CREATE FUNCTION webos_legal.purge_private_project(who text,file_id uuid) RETURNS text[]
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
    IF EXISTS(SELECT FROM webos_legal.receipt_editions r WHERE (r.subject,r.item)=(who,file_id)) THEN
        RAISE EXCEPTION 'Accepted legal billing must be retained' USING ERRCODE='23503';
    END IF;
    RETURN (SELECT r.attachments FROM webos_legal.purge_unreferenced_editions(who,file_id,'{}') r);
END;
$$;

REVOKE ALL ON FUNCTION webos_legal.purge_private_project(text,uuid),
    webos_legal.purge_unreferenced_editions(text,uuid,bigint[]) FROM PUBLIC;
INSERT INTO webos_files.private_project_cleanup(app,function_schema,function_name,edition_function,receipt_editions,capture_full_project)
VALUES('legal-case-management','webos_legal','purge_private_project','purge_unreferenced_editions','webos_legal.receipt_editions',false);

COMMIT;
