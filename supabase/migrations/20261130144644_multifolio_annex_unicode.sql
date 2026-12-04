-- Render only from the saved revision. Already-cached revisions remain untouched.
CREATE OR REPLACE FUNCTION private.multifolio_render_pdf(p_details jsonb,p_revision bigint)
RETURNS bytea LANGUAGE plpgsql STABLE SET search_path='' AS $$
DECLARE
 label_lines text[];
 label_line text;
 cp int;
 glyph record;
 glyph_ids jsonb;
 advances int[];
 glyph_slot int;
 glyph_index int := 0;
 glyph_count int;
 group_size constant int := 100;
 font_index int := 0;
 active_font int;
 char_name text;
 char_procs text;
 differences text;
 widths text;
 unicode_pairs text;
 cmap text;
 glyph_source text;
 glyph_bitmap bytea;
 glyph_width int;
 advance int;
 source_offset int;
 font_resources text;
 utf16 text;
 bitmaps bytea[];
 bitmap_index int;
 hex_digit text;
 missing_name text;
 line_width int;
 max_width constant int := 720; -- 495 pt at 11 pt with a 1/16 font matrix.
 encoded_run text;
 rendered_line text;
 rendered_lines text[];
 page_number int;
 row_number int;
 page_count int;
 stream text;
 kids text;
 objects text[] := ARRAY['<< /Type /Catalog /Pages 2 0 R >>',''];
 newline constant text := chr(10);
 pdf text := '%PDF-1.4'||chr(10);
 offsets int[];
 object_number int;
 xref int;
BEGIN
 label_lines := ARRAY['Anexo interno de folios',
  'Empresa: '||coalesce(p_details->>'company',''),
  'Cliente: '||coalesce(p_details->>'customer',''),
  'Factura (serie y folio): '||concat_ws(' ',p_details->>'serie',p_details->>'folio'),
  'UUID: '||coalesce(p_details->>'uuid',''),
  'Fecha de emisión: '||coalesce(p_details->>'issued_at',''),
  'Revisión: '||p_revision::text,'','Folios internos de operación'];
 label_lines := label_lines || ARRAY(
  SELECT folio FROM jsonb_array_elements_text(p_details->'folios') WITH ORDINALITY AS f(folio,ordinal)
  ORDER BY ordinal
 );
 SELECT array_agg(regexp_replace(line,'[[:cntrl:]]',' ','g') ORDER BY ordinal)
 INTO label_lines FROM unnest(label_lines) WITH ORDINALITY AS labels(line,ordinal);

 -- Type 3 subsets embed only the glyphs used by this annex. Each font has a
 -- ToUnicode map, including surrogate pairs, so readers can recover the text.
 SELECT jsonb_object_agg(codepoint,index),count(*) INTO glyph_ids,glyph_count
 FROM (
  SELECT codepoint,row_number() OVER (ORDER BY codepoint)-1 AS index
  FROM (SELECT DISTINCT ascii(c) AS codepoint
        FROM unnest(string_to_array(array_to_string(label_lines,''),NULL)) AS chars(c)) AS used
 ) AS indexed;
 SELECT array_agg(g.bitmap ORDER BY digits.ordinal) INTO bitmaps
 FROM unnest(string_to_array('0123456789ABCDEFU+',NULL)) WITH ORDINALITY AS digits(ch,ordinal)
 JOIN private.multifolio_annex_glyphs g ON g.codepoint=ascii(digits.ch);

 FOR glyph IN
  SELECT used.key::int AS codepoint,g.bitmap,g.nonspacing
  FROM jsonb_each_text(glyph_ids) AS used
  LEFT JOIN private.multifolio_annex_glyphs g ON g.codepoint=used.key::int
  ORDER BY used.value::int
 LOOP
  cp := glyph.codepoint;
  glyph_slot := glyph_index % group_size;
  IF glyph_slot=0 THEN
   char_procs := '';
   differences := '';
   widths := '';
   unicode_pairs := '';
  END IF;

  glyph_bitmap := glyph.bitmap;
  IF glyph_bitmap IS NULL THEN
   -- An absent drawing is shown as its exact hexadecimal code point.
   -- Extraction still returns the original character via ToUnicode.
   missing_name := 'U+'||upper(to_hex(cp));
   glyph_width := 8*length(missing_name);
   advance := glyph_width;
   glyph_source := '';
   source_offset := 0;
   FOREACH hex_digit IN ARRAY string_to_array(missing_name,NULL) LOOP
    bitmap_index := strpos('0123456789ABCDEFU+',hex_digit);
    glyph_source := glyph_source || format(
     'q 8 0 0 16 %s 0 cm BI /W 8 /H 16 /IM true /D [1 0] /F /AHx ID %s> EI Q',
     source_offset,encode(bitmaps[bitmap_index],'hex'))||newline;
    source_offset := source_offset+8;
   END LOOP;
   source_offset := 0;
  ELSE
   glyph_width := octet_length(glyph_bitmap)/2;
   advance := CASE WHEN glyph.nonspacing THEN 0 ELSE glyph_width END;
   source_offset := advance-glyph_width;
   glyph_source := format(
    'q %s 0 0 16 %s 0 cm BI /W %s /H 16 /IM true /D [1 0] /F /AHx ID %s> EI Q',
    glyph_width,source_offset,glyph_width,encode(glyph_bitmap,'hex'))||newline;
  END IF;
  advances := array_append(advances,advance);
  stream := format('%s 0 %s 0 %s 16 d1',advance,source_offset,advance)||newline||glyph_source;
  objects := array_append(objects,format('<< /Length %s >>',octet_length(stream))||newline||
    'stream'||newline||stream||'endstream');
  char_name := '/g'||glyph_slot;
  char_procs := char_procs||format(' %s %s 0 R',char_name,cardinality(objects));
  differences := differences||' '||char_name;
  widths := widths||' '||advance;
  utf16 := CASE WHEN cp<65536 THEN lpad(to_hex(cp),4,'0')
   ELSE to_hex(55296+(cp-65536)/1024)||to_hex(56320+(cp-65536)%1024) END;
  unicode_pairs := unicode_pairs||format('<%s> <%s>',lpad(to_hex(glyph_slot),2,'0'),utf16)||newline;

  glyph_index := glyph_index+1;
  IF glyph_slot=group_size-1 OR glyph_index=glyph_count THEN
   cmap := concat_ws(newline,
    '/CIDInit /ProcSet findresource begin','12 dict begin','begincmap',
    '/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def',
    '/CMapName /RoteroAnnexUnicode def','/CMapType 2 def',
    '1 begincodespacerange','<00> <FF>','endcodespacerange',
    (glyph_slot+1)||' beginbfchar')||newline||unicode_pairs||
    concat_ws(newline,'endbfchar','endcmap','CMapName currentdict /CMap defineresource pop','end','end','');
   objects := array_append(objects,format('<< /Length %s >>',octet_length(cmap))||newline||
    'stream'||newline||cmap||'endstream');
   objects := array_append(objects,format(
    '<< /Type /Font /Subtype /Type3 /FontBBox [-16 0 64 16] /FontMatrix [0.0625 0 0 0.0625 0 0]'
    ' /CharProcs <<%s >> /Encoding << /Type /Encoding /Differences [0%s] >>'
    ' /FirstChar 0 /LastChar %s /Widths [%s ] /Resources << >> /ToUnicode %s 0 R >>',
    char_procs,differences,glyph_slot,widths,cardinality(objects)));
   font_resources := concat(font_resources,format(' /F%s %s 0 R',font_index,cardinality(objects)));
   font_index := font_index+1;
  END IF;
 END LOOP;

 FOREACH label_line IN ARRAY label_lines LOOP
  line_width := 0;
  active_font := NULL;
  rendered_line := '';
  encoded_run := '';
  FOR cp IN SELECT ascii(ch) FROM unnest(string_to_array(label_line,NULL)) AS chars(ch) LOOP
   glyph_index := (glyph_ids->>cp::text)::int;
   advance := advances[glyph_index+1];
   IF line_width+advance>max_width THEN
    rendered_lines := array_append(rendered_lines,rendered_line||'<'||encoded_run||'> Tj');
    line_width := 0;
    active_font := NULL;
    rendered_line := '';
    encoded_run := '';
   END IF;
   font_index := glyph_index/group_size;
   IF active_font IS DISTINCT FROM font_index THEN
    IF encoded_run<>'' THEN rendered_line := rendered_line||'<'||encoded_run||'> Tj '; END IF;
    rendered_line := rendered_line||format('/F%s 11 Tf ',font_index);
    active_font := font_index;
    encoded_run := '';
   END IF;
   encoded_run := encoded_run||lpad(to_hex(glyph_index%group_size),2,'0');
   line_width := line_width+advance;
  END LOOP;
  IF encoded_run<>'' THEN rendered_line := rendered_line||'<'||encoded_run||'> Tj'; END IF;
  rendered_lines := array_append(rendered_lines,rendered_line);
 END LOOP;

 page_count := (cardinality(rendered_lines)+38)/39;
 FOR page_number IN 1..page_count LOOP
  stream := 'BT'||newline;
  FOR row_number IN ((page_number-1)*39+1)..least(page_number*39,cardinality(rendered_lines)) LOOP
   stream := stream||format('1 0 0 1 48 %s Tm %s',795-18*((row_number-1)%39),rendered_lines[row_number])||newline;
  END LOOP;
  stream := stream||'ET'||newline;
  object_number := cardinality(objects)+1;
  kids := concat(kids,format(' %s 0 R',object_number));
  objects := objects||ARRAY[
   format('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font <<%s >> >> /Contents %s 0 R >>',
    font_resources,object_number+1),
   format('<< /Length %s >>',octet_length(stream))||newline||'stream'||newline||stream||'endstream'];
 END LOOP;
 objects[2] := format('<< /Type /Pages /Kids [%s ] /Count %s >>',kids,page_count);
 FOR object_number IN 1..cardinality(objects) LOOP
  offsets := array_append(offsets,octet_length(pdf));
  pdf := pdf||object_number||' 0 obj'||newline||objects[object_number]||newline||'endobj'||newline;
 END LOOP;
 xref := octet_length(pdf);
 pdf := pdf||'xref'||newline||'0 '||(cardinality(objects)+1)||newline||'0000000000 65535 f '||newline;
 FOREACH object_number IN ARRAY offsets LOOP
  pdf := pdf||lpad(object_number::text,10,'0')||' 00000 n '||newline;
 END LOOP;
 RETURN convert_to(pdf||'trailer'||newline||format('<< /Size %s /Root 1 0 R >>',cardinality(objects)+1)||newline||
  'startxref'||newline||xref||newline||'%%EOF'||newline,'UTF8');
END $$;
REVOKE ALL ON FUNCTION private.multifolio_render_pdf(jsonb,bigint) FROM PUBLIC,anon,authenticated,service_role;
