// A stream owns a descriptor and a FIFO of immutable file ranges. Only
// the rendering thread touches the Tungsten heap, scene and GPU objects.
#include <pthread.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>

enum { MAX_READS=32 };
typedef struct {
    char *data;
    off_t offset;
    int id, vertices, triangles;
    size_t length;
    bool ok;
} PageRequest;

struct PageReader {
    struct PageReader *next;
    pthread_mutex_t mutex;
    pthread_cond_t ready;
    pthread_t worker;
    int id, fd, head, count, complete;
    bool stop;
    PageRequest jobs[MAX_READS];
};

static void *read_pages(void *context) {
    PageReader *r=context;
    pthread_mutex_lock(&r->mutex);
    while(!r->stop) {
        if(r->complete==r->count) {
            pthread_cond_wait(&r->ready,&r->mutex);
            continue;
        }
        // Removing a completed head cannot change head+complete. This
        // slot remains owned by the worker until it publishes complete.
        PageRequest *p=&r->jobs[(r->head+r->complete)%MAX_READS];
        pthread_mutex_unlock(&r->mutex);
        size_t pos=0;
        p->data=malloc(p->length);
        while(p->data && pos<p->length) {
            ssize_t n=pread(r->fd,p->data+pos,p->length-pos,p->offset+pos);
            if(n<0 && errno==EINTR) continue;
            if(n<=0) break;
            pos+=(size_t)n;
        }
        p->ok=pos==p->length;
        pthread_mutex_lock(&r->mutex);
        r->complete++;
    }
    pthread_mutex_unlock(&r->mutex);
    return NULL;
}

static void close_readers(PageReader *r) {
    while(r) {
        PageReader *next=r->next;
        pthread_mutex_lock(&r->mutex);
        r->stop=true;
        pthread_cond_signal(&r->ready);
        pthread_mutex_unlock(&r->mutex);
        pthread_join(r->worker,NULL);
        pthread_cond_destroy(&r->ready);
        pthread_mutex_destroy(&r->mutex);
        close(r->fd);
        for(int i=0;i<MAX_READS;i++) free(r->jobs[i].data);
        free(r);
        r=next;
    }
}

V w_tu_reader(V handle,V path) {
    Assets *a=assets(handle);
    int fd=open(str(path),O_RDONLY|O_CLOEXEC);
    if(fd<0) return W_NIL;
    PageReader *r=calloc(1,sizeof(*r));
    if(!r || pthread_mutex_init(&r->mutex,NULL)) goto fail;
    if(pthread_cond_init(&r->ready,NULL)) goto mutex;
    r->fd=fd;
    r->next=a->readers;
    r->id=r->next ? r->next->id+1 : 1;
    if(pthread_create(&r->worker,NULL,read_pages,r)) goto cond;
    a->readers=r;
    return w_int(r->id);
cond:
    pthread_cond_destroy(&r->ready);
mutex:
    pthread_mutex_destroy(&r->mutex);
fail:
    free(r);
    close(fd);
    return W_NIL;
}

static PageReader *reader_for(Assets *a,int id) {
    PageReader *r=a->readers;
    while(r && r->id!=id) r=r->next;
    return r;
}

V w_tu_request_page(V handle,V reader,V id,V offset,V vertices,V triangles) {
    PageReader *r=reader_for(assets(handle),I(reader));
    int n=I(vertices), t=I(triangles);
    if(!r || n<3 || n>65535 || t<1 || t>65535) return W_FALSE;
    pthread_mutex_lock(&r->mutex);
    bool ok=r->count<MAX_READS;
    if(ok) {
        int i=(r->head+r->count)%MAX_READS;
        r->jobs[i]=(PageRequest){.offset=(off_t)number(offset),.id=I(id),
            .vertices=n,.triangles=t,.length=36u*n+6u*t};
        r->count++;
        pthread_cond_signal(&r->ready);
    }
    pthread_mutex_unlock(&r->mutex);
    return YES(ok);
}

// A negative slot discards a stale request. No disk IO, waiting for
// completion or GPU submission takes place under the queue lock.
V w_tu_poll_page(V handle,V reader,V id,V slot_id,V idx,V offset) {
    Assets *a=assets(handle);
    PageReader *r=reader_for(a,I(reader));
    if(!r) return W_FALSE;
    pthread_mutex_lock(&r->mutex);
    if(!r->complete) {
        pthread_mutex_unlock(&r->mutex);
        return W_NIL;
    }
    PageRequest p=r->jobs[r->head];
    r->jobs[r->head]=(PageRequest){0};
    r->head=(r->head+1)%MAX_READS;
    r->complete--;
    r->count--;
    pthread_mutex_unlock(&r->mutex);
    V result=W_FALSE;
    if(p.id==I(id)) {
        if(I(slot_id)<0) result=W_TRUE;
        else if(p.ok) result=upload_cluster(a,I(slot_id),p.data,p.length,p.vertices,p.triangles,I(idx),I(offset));
    }
    free(p.data);
    return result;
}
