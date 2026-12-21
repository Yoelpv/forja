# Forja

App para entrenadores personales: clientes, rutina de la semana, sesión guiada con vídeo, dieta y progreso.

- `index.html`: la app completa.
- `config.js`: dirección y clave pública del proyecto de Supabase. Vacío = modo demostración.
- `supabase.sql`: tablas, permisos y funciones. Se pega una vez en el SQL Editor de Supabase.

Cada entrenador crea su cuenta con correo y contraseña y tiene sus datos aislados. Cada cliente entra con el enlace que le genera su entrenador y solo ve lo suyo. Para pausar a un entrenador, poner `activo = false` en su fila de `tenants`.
