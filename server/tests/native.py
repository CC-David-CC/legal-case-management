"""Run Legal Case Management project and isolation checks as the non-owner Files database role."""
from contextlib import contextmanager
from copy import deepcopy
from hashlib import sha256
import base64
import json
import secrets
import time
from uuid import uuid4

import psycopg


def verify(database, start, reference, *, catalog=False):
    checks = []
    timings = {}
    if database != 'webos_qa_legal_native01' and not database.startswith('webos_qa_legal_catalog'):
        raise ValueError('Use the isolated Legal Case Management database')
    with psycopg.connect(dbname=database) as db:
        sql = db.execute
        sql("SET LOCAL statement_timeout='45s'")
        epochs = sql('SELECT t.epoch::text,a.epoch::text FROM webos_files.tree_authority t CROSS JOIN webos_files.admission_authority a').fetchone()

        def check(label, matched):
            assert matched, label
            checks.append(label)

        def account(preview):
            who, sid = 'user:'+str(uuid4()), str(uuid4())
            x, y = [secrets.token_urlsafe(32) for _ in range(2)]
            sql('INSERT INTO webos_identity.account(subject,username,password_hash,created) VALUES(%s,%s,%s,1)',
                (who,'qalegal'+uuid4().hex[:12],'unusable'))
            sql('INSERT INTO webos_identity.registered_session VALUES(%s,%s,%s,0,%s,%s,%s)',
                (secrets.token_urlsafe(32),sid,who,int(time.time())+900,x,y))
            sql('INSERT INTO webos_teams.enrolled VALUES(%s)',(who,))
            if preview:
                sql("INSERT INTO webos_files.app_preview VALUES('legal-case-management',%s)",(who,))
            return who,sid,x,y,*epochs

        @contextmanager
        def session(identity):
            with db.transaction():
                sql('SET LOCAL ROLE webos_live_files')
                assert sql('SELECT rolsuper,rolbypassrls FROM pg_roles WHERE rolname=current_user').fetchone()==(False,False)
                for name,value in zip(('subject','session','key_x','key_y','tree_epoch','admission_epoch'),identity,strict=True):
                    sql('SELECT set_config(%s,%s,true)',('webos_files.'+name,value))
                if sql('SELECT webos_files.open_home()').fetchone()==('pending',):
                    sql("SELECT webos_files.finish_tree_home(ARRAY['Documents'])")
                yield
                sql('RESET ROLE')

        projects = {}

        def save(name, project, prior=None):
            body = json.dumps(project,indent=2,ensure_ascii=False).encode()
            if catalog:
                if name not in projects:
                    projects[name] = uuid4()
                item = projects[name]
                saved, title, accepted, digest, size = sql('SELECT * FROM webos_legal.save_project(%s,%s,%s,%s)',
                    (item,name,revision(prior) if prior else None,body)).fetchone()
                assert saved == item and title == name
                return saved, int(accepted.rsplit('.',1)[1]), digest, size, True
            row = sql('SELECT * FROM webos_files.accept_transfer(%s,%s,%s,%s,%s)',([name],prior[2] if prior else None,
                body,sha256(body).hexdigest(),revision(prior) if prior else None)).fetchone()
            assert row[4] is True
            return row

        def revision(row):
            return f'{row[0]}.{row[1]}'

        def opened(name, row):
            if catalog:
                body, = sql('SELECT body FROM webos_legal.open_project(%s,%s)',(row[0],revision(row))).fetchone()
            else:
                body, = sql('SELECT webos_files.open_generated(%s,%s,%s)',([name],*row[:2])).fetchone()
            assert sha256(body).hexdigest()==row[2] and len(body)==row[3]
            return json.loads(body)

        def reject(label, code, act):
            try:
                with db.transaction():
                    act()
            except psycopg.Error as exc:
                assert exc.sqlstate == code,(label,exc.sqlstate,str(exc))
            else:
                raise AssertionError(label)
            checks.append(label)

        manager, worker, outsider = [account(preview) for preview in (True,True,False)]
        filename = 'Carrier claim.legalcase'

        def collections(document):
            return document['backup']['collections']

        def matter(document):
            return collections(document)['matters'][0]

        def bill(document):
            return collections(document)['bills'][0]

        primary = dict(id='alder',name='Alder Office',zone='America/Los_Angeles')
        tokyo = dict(id='tokyo',name='Tokyo Office',zone='Asia/Tokyo')
        london = dict(id='london',name='London Office',zone='Europe/London')
        rich = deepcopy(reference)
        rich['office'] = primary
        book = {key:deepcopy(reference[key]) for key in ('backup','files')}
        book['backup']['settings']['currency']='JPY'
        book['timer'] = dict(running=True,startedAt=1798761600000,accumulated=60000,
            matterId=matter(book)['id'],description='Recheck translated receipt',categoryId='')
        matter(book)['description']='CLAIM-11 Tokyo warehouse'
        uk = {key:deepcopy(start[key]) for key in ('backup','files')}
        uk['backup']['settings']['currency']='GBP'
        rich['offices'] = [dict(office=tokyo,document=book),dict(office=london,document=uk)]
        changed = deepcopy(rich)
        matter(changed)['notes']='Supplier withdrew duplicate handling charge.'
        paths = list(reference['files'])
        originals = {sha256(base64.b64decode(value)).hexdigest():base64.b64decode(value) for value in reference['files'].values()}

        with session(manager):
            first = save(filename,start)
            check('ZIP starter reconstructs exactly',opened(filename,first)==start)
            second = save(filename,reference,first)
            check('ZIP reference claim, issued bill and three original attachments reconstruct',opened(filename,second)==reference)
            third = save(filename,rich,second)
            check('Three offices keep separate currencies, activity IDs, order, timer and attachments',opened(filename,third)==rich)
            fourth = save(filename,changed,third)
            check('One note edit changes the accepted digest',opened(filename,fourth)==changed and fourth[2]!=third[2])
            if catalog:
                check('Catalog lists the current receipt only',sql(
                    'SELECT id,title,revision,digest,size FROM webos_legal.list_projects(NULL)').fetchall()==
                    [(fourth[0],filename,revision(fourth),fourth[2],fourth[3])])
                reject('Opening a stale expected revision fails','WF409',lambda:opened(filename,third))
            reject('A stale revision cannot overwrite the accepted note','WF409',lambda:save(filename,rich,third))

            for label, alter in (
                ('Matter references a client present only in another office',lambda d:collections(d)['contacts'].clear()),
                ('Missing matter for a document',lambda d:collections(d)['documents'][0].update(matterId='unknown')),
                ('Missing matter for timer in Tokyo',lambda d:d['offices'][0]['document']['timer'].update(matterId='missing')),
                ('Repeated office profile ID',lambda d:d['offices'][1]['office'].update(id='tokyo')),
                ('Case-insensitive duplicated office name',lambda d:d['offices'][1]['office'].update(name='tokyo office')),
                ('Non-IANA office zone',lambda d:d['offices'][0]['office'].update(zone='Tokyo')),
                ('Duplicate bill line IDs',lambda d:bill(d)['lines'].append(deepcopy(bill(d)['lines'][0]))),
                ('Time line total inconsistent with minutes and rate',lambda d:bill(d)['lines'][0].update(amountCents=12501)),
                ('Time entry no longer allocated to the issued bill',lambda d:collections(d)['activities'][0].update(billId=None)),
                ('Payment applied outside its assigned matter',lambda d:collections(d)['payments'].append(
                    dict(id='bad-payment',billId=bill(d)['id'],matterId='wrong',amountCents=100))),
                ('Issued bill rewrite with internally consistent total',lambda d:bill(d)['lines'][0].update(minutes=60,amountCents=10000)),
                ('Change of currency after issue',lambda d:d['backup']['settings'].update(currency='GBP')),
                ('Delete issued bill with allocation cleared',lambda d:(collections(d)['bills'].clear(),collections(d)['activities'][0].update(billId=None))),
                ('Missing original bytes',lambda d:d['files'].pop(paths[0])),
                ('Unreferenced original bytes',lambda d:d['files'].update({'docs/extra/a.txt':'YQ=='})),
                ('Incorrect attachment size',lambda d:collections(d)['documents'][0]['file'].update(size=2)),
                ('Bad base64 attachment',lambda d:d['files'].update({paths[0]:'!'})),
                ('Traversal path in original reference',lambda d:collections(d)['documents'][0]['file'].update(path='docs/../disposition.txt')),
                ('Incorrect app marker',lambda d:d.update(app='crm')),
                ('File identity substitution',lambda d:d.update(projectId=str(uuid4()))),
                ('Fractional minor units',lambda d:collections(d)['accounts'][0].update(openingBalanceCents=0.25)),
                ('Money value outside the editable format range',lambda d:collections(d)['accounts'][0].update(openingBalanceCents=9007199254740992)),
                ('Structured money value',lambda d:collections(d)['accounts'][0].update(openingBalanceCents={'cents':2})),
                ('Repeated immutable editor identity',lambda d:collections(d)['users'].extend([
                    dict(id='reviewer-a',webosSubject=manager[0]),dict(id='reviewer-b',webosSubject=manager[0])])),
            ):
                invalid=deepcopy(changed)
                alter(invalid)
                reject(label,'22023',lambda:save(filename,invalid,fourth))
            check('Invalid edits preserve the accepted case book',opened(filename,fourth)==changed)
            reject('Runtime cannot read private Legal Case Management fields','42501',
                   lambda:sql('SELECT count(*) FROM webos_legal.field_fact'))

            corrected = deepcopy(changed)
            bill(corrected).update(status='void',voidedAt='2027-01-02T12:00:00.000Z')
            collections(corrected)['activities'][0].update(billId=None)
            fifth = save(filename,corrected,fourth)
            check('Voiding retains issued lines and releases the work once',opened(filename,fifth)==corrected)
            reject('Voided bill cannot be reissued in place','22023',lambda:save(filename,changed,fifth))

            scale = deepcopy(start)
            for index in range(1,201):
                client=deepcopy(collections(reference)['contacts'][0])
                client.update(id=f'client-{index}',firstName=f'Client {index}')
                collections(scale)['contacts'].append(client)
                case=deepcopy(matter(reference))
                case.update(id=f'matter-{index}',clientId=client['id'],number=index,displayNumber=f'{index:05d}-Client')
                collections(scale)['matters'].append(case)
            then=time.monotonic()
            large=save('Scale.legalcase',scale)
            timings['scaleSaveSeconds']=round(time.monotonic()-then,3)
            then=time.monotonic()
            check('200 clients and matters regenerate in their accepted order',opened('Scale.legalcase',large)==scale)
            timings['scaleReopenSeconds']=round(time.monotonic()-then,3)

        with session(worker):
            reject('Separate account cannot read a known manager revision',
                   'WF404' if catalog else 'WF409',lambda:opened(filename,fifth))
            if catalog:
                check('Worker catalog does not list the manager case',
                      sql('SELECT id FROM webos_legal.list_projects(NULL)').fetchall()==[])
                projects.clear()
            own=save(filename,start)
            check('Same filename and project key are independent in another account',own[0]!=first[0])
        with session(outsider):
            reject('Ordinary account cannot save a restricted legal project','42501',lambda:save(filename,start))
            if catalog:
                reject('Ordinary account cannot list legal projects','42501',
                       lambda:sql('SELECT * FROM webos_legal.list_projects(NULL)'))

        check('A single edited note created one scalar and zero new order rows',sql("""
            SELECT (SELECT count(*) FROM webos_legal.field_fact WHERE subject=%s AND item=%s AND since=4),
                   (SELECT count(*) FROM webos_legal.record_order WHERE subject=%s AND item=%s AND since=4)
            """,(manager[0],first[0],manager[0],first[0])).fetchone()==(1,0))
        typed=sql("""SELECT office,cents FROM webos_legal.field_fact
            WHERE subject=%s AND item=%s AND starts_with(native_key,'bill-lines:') AND path=ARRAY['amountCents']
              AND until IS NULL AND kind='money' ORDER BY office""",(manager[0],first[0])).fetchall()
        check('Each office keeps its own typed bill line amount',typed==[('',12500),('tokyo',12500)])
        check('An active work allocation stores one forward edge and derives the reverse ID',sql("""
            SELECT count(*) FILTER (WHERE native_key LIKE 'bill-lines:%%'),
                   count(*) FILTER (WHERE native_key LIKE 'activities:%%' AND path=ARRAY['billId'])
            FROM webos_legal.record_link WHERE subject=%s AND item=%s AND office='' AND since<=4 AND (until IS NULL OR until>4)
            """,(manager[0],first[0])).fetchone()==(1,0))
        for digest, original in originals.items():
            check('An exact original can be referenced by both offices',sql("""
                SELECT count(*) FROM webos_legal.attachment_path WHERE subject=%s AND item=%s AND digest=%s AND until IS NULL
                """,(manager[0],first[0],digest)).fetchone()==(2,)
                and sql('SELECT bytes FROM webos_files.content WHERE digest=%s',(digest,)).fetchone()==(original,))
        check('No generated case edition stores serialized project bytes',sql("""
            SELECT count(*) FROM webos_files.revision r JOIN webos_files.content USING(digest)
            WHERE r.codec='legal-case-management/1-json-1'
            """).fetchone()==(0,))
        for edition,book in [(first,start),(second,reference),(fourth,changed)]:
            body, = sql('SELECT webos_files.revision_bytes(%s,%s,%s)',(manager[0],*edition[:2])).fetchone()
            check(f'Historical edition {edition[1]} preserves the document and digest',
                  json.loads(body)==book and sha256(body).hexdigest()==edition[2])
        sql('SET CONSTRAINTS ALL IMMEDIATE')
        db.rollback()
    return dict(checks=checks,timings=timings)
