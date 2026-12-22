-- psql obtains the application password from the local environment
\getenv pw APP_PASSWORD
CREATE ROLE ifarm_api LOGIN NOSUPERUSER NOBYPASSRLS PASSWORD :'pw';
GRANT ifarm_runtime TO ifarm_api;
