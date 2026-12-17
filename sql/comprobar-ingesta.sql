-- Fragmentos y dimensiones de los vectores por documento tras la ingesta.
SELECT metadata->>'nombre_documento' AS documento,
       COUNT(*)                      AS fragmentos,
       MIN(vector_dims(embedding))   AS dimensiones,
       MAX(metadata->>'fecha_carga') AS fecha_carga
FROM wf02_politicas_ferrobrujula_vectores
GROUP BY 1
ORDER BY 1;
