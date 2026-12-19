BEGIN;
CREATE TABLE IF NOT EXISTS public.mp_npcs (
 owner uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
 id text NOT NULL CHECK (length(id)<=100),
 payload jsonb NOT NULL CHECK (jsonb_typeof(payload)='object' AND octet_length(payload::text)<=2000000),
 PRIMARY KEY(owner,id)
);
ALTER TABLE public.mp_npcs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.mp_npcs FROM anon, PUBLIC;
GRANT USAGE ON SCHEMA public TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.mp_npcs TO authenticated;
DROP POLICY IF EXISTS mp_npc_owner ON public.mp_npcs;
CREATE POLICY mp_npc_owner ON public.mp_npcs FOR ALL TO authenticated USING (owner=auth.uid()) WITH CHECK (owner=auth.uid());
CREATE OR REPLACE FUNCTION public.mp_npc_limit() RETURNS trigger LANGUAGE plpgsql SET search_path=public,pg_temp AS $$
BEGIN
 PERFORM pg_advisory_xact_lock(hashtextextended('npc:'||NEW.owner::text,0));
 IF NOT EXISTS (SELECT 1 FROM public.mp_npcs WHERE owner=NEW.owner AND id=NEW.id) AND (SELECT count(*) FROM public.mp_npcs WHERE owner=NEW.owner)>=20 THEN
 RAISE EXCEPTION 'Maximum 20 NPCs per account';
 END IF;
 RETURN NEW;
END; $$;
DROP TRIGGER IF EXISTS mp_npc_limit ON public.mp_npcs;
CREATE TRIGGER mp_npc_limit BEFORE INSERT ON public.mp_npcs FOR EACH ROW EXECUTE FUNCTION public.mp_npc_limit();
COMMIT;
