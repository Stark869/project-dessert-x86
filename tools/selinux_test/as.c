/* as UID CONTEXT PROGRAM ARGS...: run a program as an app would be (uid + SELinux context). Test only (tools/qemu_selinux_test.py).
 * No C library: gcc -static -nostdlib -Os -fno-stack-protector -fno-builtin -fno-tree-loop-distribute-patterns -o as as.c */
static long s(long n,long a,long b,long c){long r;__asm__ volatile("syscall":"=a"(r):"a"(n),"D"(a),"S"(b),"d"(c):"rcx","r11","memory");return r;}
__attribute__((used)) void m(long*sp){long c=sp[0];char**v=(char**)(sp+1);long u=0,n=0;for(char*p=v[1];*p;p++)u=u*10+*p-48;
if(u){s(116,0,0,0);s(119,u,u,u);s(117,u,u,u);}
if(v[2][0]!='-'){while(v[2][n])n++;long f=s(2,(long)"/proc/self/attr/current",1,0);if(s(1,f,(long)v[2],n)!=n)s(1,2,(long)"setcon failed\n",14);s(3,f,0,0);}
long r=s(59,(long)v[3],(long)(v+3),(long)(v+c+1));s(1,2,(long)"exec failed\n",12);s(60,r?1:0,0,0);}
__asm__(".globl _start\n_start: mov %rsp,%rdi\nand $-16,%rsp\ncall m\n");
