// What the two programs of this benchmark should output, computed without
// either: the plain conversion, or the edit (grade, glow, logo, title), in
// double precision with a true Gaussian (8 sigma, border repeated), rounded
// once to yuv420p10le (BT.709 limited range, chroma sited left).
// ref plain|edit raw.rgba w h first step count out logo.rgba lx ly lw lh title.rgba tx ty tw th contrast sat sigma opacity
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <dispatch/dispatch.h>
#include <stdint.h>
static double clip(double v){return v<0?0:v>1?1:v;}
static unsigned char*map(const char*p,size_t*n){int f=open(p,O_RDONLY);struct stat s;fstat(f,&s);*n=s.st_size;void*m=mmap(0,s.st_size,PROT_READ,MAP_PRIVATE,f,0);if(m==MAP_FAILED){perror(p);exit(1);}return m;}
static void over(double*c,int w,int h,const char*path,int lx,int ly,int lw,int lh){size_t n;unsigned char*l=map(path,&n);if(n!=(size_t)lw*lh*4){fprintf(stderr,"size of %s\n",path);exit(1);}
  for(int y=0;y<lh;y++)for(int x=0;x<lw;x++){int X=lx+x,Y=ly+y;if(X<0||Y<0||X>=w||Y>=h)continue;unsigned char*p=l+4*((size_t)y*lw+x);double a=p[3]/255.0;double*d=c+3*((size_t)Y*w+X);for(int k=0;k<3;k++)d[k]=p[k]/255.0*a+d[k]*(1-a);} munmap(l,n);}
int main(int c,char**v){
  int edit=!strcmp(v[1],"edit");size_t n;unsigned char*raw=map(v[2],&n);int w=atoi(v[3]),h=atoi(v[4]),first=atoi(v[5]),step=atoi(v[6]),count=atoi(v[7]);FILE*o=fopen(v[8],"wb");
  double C=0,s=0,sig=0,op=0;if(edit){C=atof(v[19]);s=atof(v[20]);sig=atof(v[21]);op=atof(v[22]);}
  size_t px=(size_t)w*h;double*A=malloc(px*24),*B=malloc(px*24),*T=malloc(px*24);uint16_t*Y=malloc(px*2),*U=malloc(px/2),*V=malloc(px/2);
  int r=(int)ceil(8*sig);double*g=calloc(2*r+1,8),S=0;for(int i=-r;i<=r;i++){g[i+r]=sig>0?exp(-i*(double)i/(2*sig*sig)):1;S+=g[i+r];}for(int i=0;i<=2*r;i++)g[i]/=S;
  dispatch_queue_t q=dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0);
  for(int f=0;f<count;f++){unsigned char*p=raw+(size_t)(first+f*step)*px*4;
    dispatch_apply(h,q,^(size_t y){for(int x=0;x<w;x++){unsigned char*e=p+4*(y*w+x);double*a=A+3*(y*w+x);double c0[3]={e[0]/255.0,e[1]/255.0,e[2]/255.0};
      if(edit){double k[3];for(int i=0;i<3;i++)k[i]=(c0[i]-.5)*C+.5;double l=.2126*k[0]+.7152*k[1]+.0722*k[2];for(int i=0;i<3;i++)c0[i]=clip(l+(k[i]-l)*s);}
      a[0]=c0[0];a[1]=c0[1];a[2]=c0[2];}});
    if(edit){
      dispatch_apply(h,q,^(size_t y){double*pad=malloc((w+2*r)*24),*a=A+3*y*w,*t=T+3*y*w;for(int i=0;i<w+2*r;i++){int x=i-r;x=x<0?0:x>=w?w-1:x;memcpy(pad+3*i,a+3*x,24);}
        memset(t,0,w*24);for(int k=0;k<=2*r;k++){double gk=g[k];double*z=pad+3*k;for(int i=0;i<3*w;i++)t[i]+=gk*z[i];}free(pad);});
      dispatch_apply(h,q,^(size_t y){double*b=B+3*y*w;memset(b,0,w*24);for(int k=-r;k<=r;k++){int yy=(int)y+k;yy=yy<0?0:yy>=h?h-1:yy;double gk=g[k+r];double*z=T+3*(size_t)yy*w;for(int i=0;i<3*w;i++)b[i]+=gk*z[i];}});
      dispatch_apply(h,q,^(size_t y){double*a=A+3*y*w,*b=B+3*y*w;for(int i=0;i<3*w;i++)a[i]=a[i]+op*(b[i]-a[i]*b[i]);});
      over(A,w,h,v[9],atoi(v[10]),atoi(v[11]),atoi(v[12]),atoi(v[13]));over(A,w,h,v[14],atoi(v[15]),atoi(v[16]),atoi(v[17]),atoi(v[18]));}
    dispatch_apply(h,q,^(size_t y){for(int x=0;x<w;x++){double*a=A+3*(y*w+x);Y[y*w+x]=(uint16_t)floor(64.5+876*(.2126*a[0]+.7152*a[1]+.0722*a[2]));}});
    dispatch_apply(h/2,q,^(size_t j){for(int i=0;i<w/2;i++){double m[3]={0,0,0};for(int b=0;b<2;b++)for(int d=-1;d<2;d++){int x=2*i+d;if(x<0)x=0;if(x>=w)x=w-1;double*a=A+3*((2*j+b)*w+x);double k=(d?1:2)/8.0;for(int z=0;z<3;z++)m[z]+=k*a[z];}
      double l=.2126*m[0]+.7152*m[1]+.0722*m[2];U[j*(w/2)+i]=(uint16_t)floor(512.5+896*(m[2]-l)/1.8556);V[j*(w/2)+i]=(uint16_t)floor(512.5+896*(m[0]-l)/1.5748);}});
    fwrite(Y,2,px,o);fwrite(U,2,px/4,o);fwrite(V,2,px/4,o);}
  fclose(o);return 0;}
