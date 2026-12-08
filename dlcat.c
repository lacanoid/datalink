/*
 dlcat - PostgreSQL SQL/MED Datalink File Filter `cat` utility
 version 0.25.1231
*/
#include <stdio.h>
#include <stdlib.h>
#include <limits.h>
#include <string.h>
#include <unistd.h>
#include <sys/wait.h>
#include <pwd.h>
#include <libpq-fe.h>

char *conninfo = "service=pg_datalink application_name=dlcat";

char resolved_path[PATH_MAX];
int wstatus;

/*
 * dlcat is installed setuid and setgid postgres, so that it can read files
 * linked with READ ACCESS DB (owned by postgres) when given a valid read
 * token. For any other file, datalink.dl_authorize() returns the path
 * unchanged, and the file must then be read with the caller's own
 * privileges, like cat(1) does. Otherwise anyone could read any file of
 * postgres, such as the database files.
 */
static int drop_privileges(void) {
    gid_t g = getgid();
    uid_t u = getuid();
    if (setgid(g) == -1 || setuid(u) == -1) return -1;
    if (getegid() != g || geteuid() != u) return -1;
    return 0;
}


/*
 * The caller must not choose the database: libpq takes the host, port,
 * service file, options and more from the environment (PGHOST,
 * PGSERVICEFILE, PGSYSCONFDIR, PGOPTIONS, HOME for ~/.pg_service.conf...).
 * A database of the caller's own could authorize any path, which would then
 * be read as postgres. So start from an empty environment.
 */
extern char **environ;
static char *empty_environment[] = { NULL };

static int clean_environment(void) {
    struct passwd *pw = getpwuid(geteuid());
    if (!pw) return -1;
    environ = empty_environment;
    if (setenv("PATH", "/usr/bin:/bin", 1) == -1 ||
        setenv("HOME", pw->pw_dir, 1) == -1 ||
        setenv("USER", pw->pw_name, 1) == -1 ||
        setenv("LOGNAME", pw->pw_name, 1) == -1) return -1;
    return 0;
}

int main(int argc, char **argv) {
    PGresult *res;
    const char *paramValues[1];

    if (clean_environment() == -1) {
        fprintf(stderr, "dlcat: cannot set up environment\n");
        exit(1);
    }

    // Connect to the database
    // conninfo is a string of keywords and values separated by spaces.
    // Create a connection

    PGconn *conn = PQconnectdb(conninfo);

    // Check if the connection is successful
    if (PQstatus(conn) != CONNECTION_OK) {
        // If not successful, print the error message and finish the connection
        printf("Error while connecting to the database server: %s\n", PQerrorMessage(conn));
        PQfinish(conn);
        exit(1);
    }

    for(int i=1;i<argc;i++) {
        paramValues[0] = argv[i];
        if(realpath(argv[i],resolved_path)) {
            paramValues[0] = resolved_path;
        }
        
        res = PQexecParams(conn,
                        "select datalink.dl_authorize($1)",
                        1,       /* one param */
                        NULL,    /* let the backend deduce param type */
                        paramValues,
                        NULL,    /* don't need param lengths since text */
                        NULL,    /* default to all text params */
                        0);      /* ask for text results */

        if (PQresultStatus(res) == PGRES_TUPLES_OK) {
            char *path = PQgetvalue(res,0,0);
            if(strlen(path)>0) {
                // dl_authorize returns true filename if authorized
                // spawn a new cat to stream the content
                pid_t pid=fork();
                if(pid == -1) {
                    perror("fork");
                    PQclear(res);
                    exit(EXIT_FAILURE);
                }
                if(!pid) {
                    // no read token was used: read as the caller, not as postgres
                    if(strcmp(path, paramValues[0]) == 0 && drop_privileges() == -1) {
                        perror("dlcat: cannot drop privileges");
                        _exit(126);
                    }
                    execl("/usr/bin/cat", "cat", path, NULL);
                    perror("dlcat: cannot run cat");
                    _exit(127);
                } else {
                    pid_t w = waitpid(pid, &wstatus, WUNTRACED | WCONTINUED);
                    if (w == -1) {
                        perror("waitpid");
                        PQclear(res);
                        exit(EXIT_FAILURE);
                    }
                }
            } else {
                fprintf(stderr, "dlcat: %s: Datalink read permission denied\n", resolved_path);
                PQclear(res);
                exit(EXIT_FAILURE);
            }
        }
        else {
            fprintf(stderr, "SELECT failed: %s", PQerrorMessage(conn));
            PQclear(res);
        }
    }

    // Close the connection and free the memory
    PQfinish(conn);
    exit(EXIT_SUCCESS);
}
