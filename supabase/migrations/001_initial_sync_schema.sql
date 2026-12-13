-- Study Notes — Migração inicial de sincronização opcional no Supabase
-- Cria tabelas espelhadas do SQLite local, índices de cursor incremental,
-- bucket privado de mídias e políticas de Row Level Security (RLS).

-- 1. Matérias
CREATE TABLE IF NOT EXISTS public.subjects (
  id TEXT PRIMARY KEY,
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  color_hex TEXT NOT NULL,
  icon_key TEXT NOT NULL,
  sort_order TEXT NOT NULL,
  is_archived BOOLEAN NOT NULL DEFAULT FALSE,
  created_at BIGINT NOT NULL,
  updated_at BIGINT NOT NULL,
  deleted_at BIGINT,
  delete_batch_id TEXT,
  updated_by_device TEXT NOT NULL DEFAULT '',
  server_updated_at BIGINT NOT NULL DEFAULT (EXTRACT(EPOCH FROM NOW()) * 1000)::BIGINT
);

-- 2. Tags globais
CREATE TABLE IF NOT EXISTS public.tags (
  id TEXT PRIMARY KEY,
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  color_hex TEXT NOT NULL,
  created_at BIGINT NOT NULL,
  updated_at BIGINT NOT NULL,
  deleted_at BIGINT,
  updated_by_device TEXT NOT NULL DEFAULT '',
  server_updated_at BIGINT NOT NULL DEFAULT (EXTRACT(EPOCH FROM NOW()) * 1000)::BIGINT
);

-- 3. Metadados de mídia deduplicada por SHA-256
CREATE TABLE IF NOT EXISTS public.media_assets (
  id TEXT NOT NULL,
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  sha256 TEXT NOT NULL,
  mime_type TEXT NOT NULL,
  original_name TEXT,
  local_rel_path TEXT NOT NULL,
  thumb_rel_path TEXT,
  byte_size INTEGER NOT NULL,
  width_px INTEGER,
  height_px INTEGER,
  remote_key TEXT,
  sync_status TEXT NOT NULL DEFAULT 'synced',
  created_at BIGINT NOT NULL,
  deleted_at BIGINT,
  updated_by_device TEXT NOT NULL DEFAULT '',
  server_updated_at BIGINT NOT NULL DEFAULT (EXTRACT(EPOCH FROM NOW()) * 1000)::BIGINT,
  PRIMARY KEY (user_id, id)
);

-- 4. Notas
CREATE TABLE IF NOT EXISTS public.notes (
  id TEXT PRIMARY KEY,
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  subject_id TEXT NOT NULL REFERENCES public.subjects(id) ON DELETE CASCADE,
  title TEXT NOT NULL DEFAULT 'Sem título',
  preview_text TEXT NOT NULL DEFAULT '',
  has_drawings BOOLEAN NOT NULL DEFAULT FALSE,
  has_media BOOLEAN NOT NULL DEFAULT FALSE,
  is_pinned BOOLEAN NOT NULL DEFAULT FALSE,
  created_at BIGINT NOT NULL,
  updated_at BIGINT NOT NULL,
  deleted_at BIGINT,
  delete_batch_id TEXT,
  updated_by_device TEXT NOT NULL DEFAULT '',
  server_updated_at BIGINT NOT NULL DEFAULT (EXTRACT(EPOCH FROM NOW()) * 1000)::BIGINT
);

-- 5. Associação Nota-Tag
CREATE TABLE IF NOT EXISTS public.note_tags (
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  note_id TEXT NOT NULL REFERENCES public.notes(id) ON DELETE CASCADE,
  tag_id TEXT NOT NULL REFERENCES public.tags(id) ON DELETE CASCADE,
  created_at BIGINT NOT NULL,
  deleted_at BIGINT,
  updated_by_device TEXT NOT NULL DEFAULT '',
  server_updated_at BIGINT NOT NULL DEFAULT (EXTRACT(EPOCH FROM NOW()) * 1000)::BIGINT,
  PRIMARY KEY (note_id, tag_id)
);

-- 6. Blocos de conteúdo (texto rico, código, imagem, vídeo, desenho)
CREATE TABLE IF NOT EXISTS public.note_blocks (
  id TEXT PRIMARY KEY,
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  note_id TEXT NOT NULL REFERENCES public.notes(id) ON DELETE CASCADE,
  parent_block_id TEXT,
  type TEXT NOT NULL,
  order_key TEXT NOT NULL,
  content_json TEXT NOT NULL,
  plain_text TEXT NOT NULL DEFAULT '',
  media_id TEXT,
  version INTEGER NOT NULL DEFAULT 1,
  updated_at BIGINT NOT NULL,
  deleted_at BIGINT,
  updated_by_device TEXT NOT NULL DEFAULT '',
  server_updated_at BIGINT NOT NULL DEFAULT (EXTRACT(EPOCH FROM NOW()) * 1000)::BIGINT
);

-- 7. Traços vetoriais de desenho (pontos em Base64 do blob Float32 little-endian)
CREATE TABLE IF NOT EXISTS public.drawing_strokes (
  id TEXT PRIMARY KEY,
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  block_id TEXT NOT NULL REFERENCES public.note_blocks(id) ON DELETE CASCADE,
  z_index INTEGER NOT NULL,
  tool_type TEXT NOT NULL,
  color_argb INTEGER NOT NULL,
  base_width DOUBLE PRECISION NOT NULL,
  opacity DOUBLE PRECISION NOT NULL,
  min_x DOUBLE PRECISION NOT NULL,
  min_y DOUBLE PRECISION NOT NULL,
  max_x DOUBLE PRECISION NOT NULL,
  max_y DOUBLE PRECISION NOT NULL,
  point_count INTEGER NOT NULL,
  points_b64 TEXT NOT NULL,
  created_at BIGINT NOT NULL,
  updated_at BIGINT NOT NULL,
  deleted_at BIGINT,
  updated_by_device TEXT NOT NULL DEFAULT '',
  server_updated_at BIGINT NOT NULL DEFAULT (EXTRACT(EPOCH FROM NOW()) * 1000)::BIGINT
);

-- 8. Referências de mídia por nota
CREATE TABLE IF NOT EXISTS public.note_media_refs (
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  note_id TEXT NOT NULL REFERENCES public.notes(id) ON DELETE CASCADE,
  media_id TEXT NOT NULL,
  server_updated_at BIGINT NOT NULL DEFAULT (EXTRACT(EPOCH FROM NOW()) * 1000)::BIGINT,
  PRIMARY KEY (note_id, media_id)
);

-- Índices para pull incremental por usuário + cursor temporal do servidor
CREATE INDEX IF NOT EXISTS idx_subjects_sync ON public.subjects (user_id, server_updated_at);
CREATE INDEX IF NOT EXISTS idx_tags_sync ON public.tags (user_id, server_updated_at);
CREATE INDEX IF NOT EXISTS idx_media_sync ON public.media_assets (user_id, server_updated_at);
CREATE INDEX IF NOT EXISTS idx_notes_sync ON public.notes (user_id, server_updated_at);
CREATE INDEX IF NOT EXISTS idx_note_tags_sync ON public.note_tags (user_id, server_updated_at);
CREATE INDEX IF NOT EXISTS idx_note_blocks_sync ON public.note_blocks (user_id, server_updated_at);
CREATE INDEX IF NOT EXISTS idx_strokes_sync ON public.drawing_strokes (user_id, server_updated_at);
CREATE INDEX IF NOT EXISTS idx_media_refs_sync ON public.note_media_refs (user_id, server_updated_at);

-- Trigger para carimbar server_updated_at em milissegundos UTC no servidor
CREATE OR REPLACE FUNCTION public.touch_server_updated_at()
RETURNS TRIGGER AS $$
BEGIN
  NEW.server_updated_at := (EXTRACT(EPOCH FROM NOW()) * 1000)::BIGINT;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DO $$
DECLARE
  tbl TEXT;
BEGIN
  FOREACH tbl IN ARRAY ARRAY[
    'subjects', 'tags', 'media_assets', 'notes',
    'note_tags', 'note_blocks', 'drawing_strokes', 'note_media_refs'
  ] LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS trg_%I_server_ts ON public.%I', tbl, tbl);
    EXECUTE format(
      'CREATE TRIGGER trg_%I_server_ts BEFORE INSERT OR UPDATE ON public.%I '
      'FOR EACH ROW EXECUTE FUNCTION public.touch_server_updated_at()',
      tbl, tbl
    );
  END LOOP;
END $$;

-- Row Level Security (RLS): cada usuário acessa exclusivamente seus próprios dados
DO $$
DECLARE
  tbl TEXT;
BEGIN
  FOREACH tbl IN ARRAY ARRAY[
    'subjects', 'tags', 'media_assets', 'notes',
    'note_tags', 'note_blocks', 'drawing_strokes', 'note_media_refs'
  ] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', tbl);
    EXECUTE format('DROP POLICY IF EXISTS owner_all ON public.%I', tbl);
    EXECUTE format(
      'CREATE POLICY owner_all ON public.%I '
      'FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id)',
      tbl
    );
  END LOOP;
END $$;

-- Bucket privado de armazenamento para imagens deduplicadas (prefixo <user_id>/<sha256>)
INSERT INTO storage.buckets (id, name, public)
VALUES ('study-media', 'study-media', FALSE)
ON CONFLICT (id) DO NOTHING;

DROP POLICY IF EXISTS study_media_owner_select ON storage.objects;
CREATE POLICY study_media_owner_select ON storage.objects
  FOR SELECT USING (
    bucket_id = 'study-media'
    AND auth.uid()::TEXT = (storage.foldername(name))[1]
  );

DROP POLICY IF EXISTS study_media_owner_insert ON storage.objects;
CREATE POLICY study_media_owner_insert ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'study-media'
    AND auth.uid()::TEXT = (storage.foldername(name))[1]
  );

DROP POLICY IF EXISTS study_media_owner_update ON storage.objects;
CREATE POLICY study_media_owner_update ON storage.objects
  FOR UPDATE USING (
    bucket_id = 'study-media'
    AND auth.uid()::TEXT = (storage.foldername(name))[1]
  );

DROP POLICY IF EXISTS study_media_owner_delete ON storage.objects;
CREATE POLICY study_media_owner_delete ON storage.objects
  FOR DELETE USING (
    bucket_id = 'study-media'
    AND auth.uid()::TEXT = (storage.foldername(name))[1]
  );
