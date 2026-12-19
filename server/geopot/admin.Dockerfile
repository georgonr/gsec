# gSec administrácia: prenesený image gsec-admin:local (rovnaký Python, závislosti a kód ako na ubuntu-tt) +
# app.py s textami gSec a logo Geopot OS. Nič sa nesťahuje ani neinštaluje.
FROM gsec-admin:local
COPY admin/app.py /app/app.py
COPY admin/geopot/ /app/geopot/
