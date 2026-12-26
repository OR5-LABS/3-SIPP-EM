"""Reference for accel.c: prints the expected result hash, computed independently."""
N=32; x=12345; A=[[0]*N for _ in range(N)]; B=[[0]*N for _ in range(N)]
s8=lambda v:((v&255)^128)-128
for i in range(N):
    for j in range(N):
        x=(x*1103515245+12345)&0xffffffff; A[i][j]=s8(x>>16)
        x=(x*1103515245+12345)&0xffffffff; B[i][j]=s8(x>>16)
h=0
for i in range(N):
    for j in range(N): h=(h*31+sum(A[i][k]*B[k][j] for k in range(N)))&0xffffffff
print(h-(1<<32) if h>>31 else h)
