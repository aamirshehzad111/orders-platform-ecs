# PyMySQL is a pure-Python MySQL driver, so the image needs no C toolchain or libmysqlclient.
import pymysql

pymysql.install_as_MySQLdb()
