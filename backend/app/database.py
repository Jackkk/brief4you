from sqlalchemy import create_engine
from sqlalchemy.orm import DeclarativeBase, sessionmaker

from .config import get_database_url

DATABASE_URL = get_database_url()

is_sqlite = DATABASE_URL.startswith("sqlite")
connect_args = {"check_same_thread": False} if is_sqlite else {}
# pool_pre_ping avoids errors when Neon closes idle connections; a 10+10 pool prevents sign-in / SSE bursts from queueing.
pool_kwargs = {} if is_sqlite else {"pool_size": 10, "max_overflow": 10, "pool_recycle": 300}
engine = create_engine(DATABASE_URL, pool_pre_ping=True, connect_args=connect_args, **pool_kwargs)
SessionLocal = sessionmaker(bind=engine, autoflush=False, expire_on_commit=False)


class Base(DeclarativeBase):
    pass


def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()
