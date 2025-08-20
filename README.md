# README
### Boletas OCR + IA (Ruby on Rails)
Este repositorio contiene el código fuente de la aplicación de prueba técnica para NICO Seguros, consta de una "mini-web" en Rails que permite subir boletas tanto en PDF como en imágenes.
Utilizando la librería de OCR de Tesseract, se extraen los datos de las boletas y luego parsea con heurística + IA (Gemini) para extraer datos básicos como `tienda`, `rut`, `fecha`, `total`, `detalle_items`.
Funciona con PostgreSQL 17.}
****
## ¿Cómo funciona?
* Subir boletas con ActiveStorage.
* ***OCR Robusto:***
    * Imágenes  ⮕ `tesseract spa+eng`.
    * PDF:  `pdftotext`.
* ***IA***
    * Gemini 1.5 utilizando JSON Puro.
    * Si la IA falla, se utiliza un fallback heurístico (Regex y parsing).
* ***Confirmación manual***: Muestra lo detectado y se puede editar antes de guardarlo en la base de datos Postgres.
****
## Stack
* Ruby on Rails
* Puma
* PostgreSQL 17
* Docker
* Tesseract
* Gemini
* ActiveStorage
* ActiveJob
* Poppler
****
## Requisitos
* Docker
* (Opcional) PostgreSQL 17 Local, si no, se puede levantar en `db` de `docker-compose`.
* Keys:
  * `GEMINI_API_KEY`(Necesaria)
****
# Inicialización
Primero inicializamos el container.
```
docker-compose up --build
```
Luego, ejecutamos el ingreso al container.
```
 docker exec -it rails_ocr_app bash
```
Dentro del container ejecutamos el bundle.
```
bundle install
```
Finalmente, se ejecuta Puma para levantar la aplicación.
```
bin/rails s -b 0.0.0.0 -p 3000
```
Para ver la aplicación, ingresamos a `localhost:3000`.
****
# Ejecución
1. Se carga la página.
2. Se sube una boleta.
3. Se extrae la información.
4. Se puede editar la información.
5. Se envía la información a la base de datos.
6. Se muestra un log de boletas procesadas.
****
# Prompt
* *“Eres un parser de boletas chilenas. Devuelve SOLO un JSON válido con esta forma: { store_name, rut, date, total, items: […] }. No incluyas texto adicional. Texto: …”*

* *“Texto de la boleta: … Extrae campos y devuelve solo el JSON.”*
****
# Conclusión
El problema se resolvió construyendo un flujo en Ruby on Rails que permite subir boletas en PDF/imágen, aplicar OCR para extraer el texto y luego pasar esa salida a un modelo de IA (Gemini) que devuelve un JSON estructurado con los campos clave: nombre del comercio, RUT, fecha, total e ítems. Para robustecerlo, añadí heurísticas manuales que corrigen fallas comunes del OCR (nombre de tienda y detección de columnas). Con más tiempo mejoraría la detección de ítems (por ejemplo entrenando un extractor supervisado con boletas reales), haría un front con Tailwind y subidas múltiples, mejoraría los prompt y haría tests automáticos para asegurar consistencia en distintos formatos de boleta.